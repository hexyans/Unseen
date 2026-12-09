import AppKit
@preconcurrency import ApplicationServices

enum WindowResizeError: LocalizedError, Equatable {
    case permissionRequired, noWindow, fullScreen, minimized, notResizable, notMovable
    case invalidSize, unavailable, unresponsive, rejected

    var errorDescription: String? {
        switch self {
        case .permissionRequired: return "请在系统设置的「隐私与安全性 → 辅助功能」中允许 Unseen 调整窗口。"
        case .noWindow: return "未找到当前窗口。请先点一下要调整的窗口，再打开此工具。"
        case .fullScreen: return "请先让目标窗口退出全屏，再调整尺寸。"
        case .minimized: return "请先从程序坞还原目标窗口，再调整尺寸。"
        case .notResizable: return "这个窗口不支持调整大小。"
        case .notMovable: return "这个窗口不支持移动。"
        case .invalidSize: return "请输入有效的长和宽，两项都应为大于零的整数（单位：点）。"
        case .unavailable: return "目标窗口已关闭或不可用。请重新选择窗口。"
        case .unresponsive: return "目标应用未响应，请稍后重试。"
        case .rejected: return "目标应用未能完成窗口尺寸调整。"
        }
    }
}

@MainActor
protocol WindowResizeWindow: AnyObject {
    var title: String { get }
    func ensureResizable() throws
    func size() throws -> CGSize
    func setSize(_ size: CGSize) throws
}

/// Positions are global AppKit points, including on displays left of or above the primary one.
@MainActor
protocol WindowPlacementWindow: WindowResizeWindow {
    func ensureMovable() throws
    func topLeft() throws -> CGPoint
    func setTopLeft(_ point: CGPoint) throws
}

extension WindowPlacementWindow {
    func placementFrame() throws -> CGRect {
        let point = try topLeft()
        let size = try size()
        return CGRect(x: point.x, y: point.y - size.height, width: size.width, height: size.height)
    }
}

enum WindowPlacementCoordinates {
    // AX and AppKit represent the same global point from opposite ends of the
    // primary display. The reflection is its own inverse, regardless of scale.
    static func flip(_ point: CGPoint, primaryMaxY: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryMaxY - point.y)
    }
}

@MainActor
protocol WindowResizeAccess {
    var isTrusted: Bool { get }
    func focusedWindow(pid: pid_t) throws -> any WindowResizeWindow
}

struct WindowResizeTarget {
    let title: String
    let currentSize: CGSize
    fileprivate let window: any WindowResizeWindow
    fileprivate let needsAccessibility: Bool
}

@MainActor
struct WindowResizeService {
    private let access: any WindowResizeAccess

    init(access: any WindowResizeAccess = AccessibilityWindowAccess()) {
        self.access = access
    }

    static func parseDimension(_ text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Int32(digits), value > 0 else { return nil }
        return Int(value)
    }

    func resolve(pid: pid_t) throws -> WindowResizeTarget {
        guard pid > 0 else { throw WindowResizeError.noWindow }
        let external = pid != ProcessInfo.processInfo.processIdentifier
        if external && !access.isTrusted {
            throw WindowResizeError.permissionRequired
        }
        let window = try access.focusedWindow(pid: pid)
        try window.ensureResizable()
        return WindowResizeTarget(title: window.title, currentSize: try window.size(), window: window,
                                  needsAccessibility: external)
    }

    func resize(_ target: WindowResizeTarget, to size: CGSize) async throws -> CGSize {
        guard [size.width, size.height].allSatisfy({
            $0 >= 1 && $0 <= CGFloat(Int32.max) && $0.rounded() == $0
        }) else { throw WindowResizeError.invalidSize }
        if target.needsAccessibility && !access.isTrusted { throw WindowResizeError.permissionRequired }
        try Task.checkCancellation()
        // Keep using the captured element even when our input panel takes keyboard focus.
        try target.window.ensureResizable()
        try target.window.setSize(size)
        var actual = try target.window.size()
        // Some apps complete the resize on their next run loop, others enforce a
        // minimum or character-cell grid. Report the resulting size in both cases.
        for delay in [50, 100, 150] {
            if actual == size { break }
            try await Task.sleep(for: .milliseconds(delay))
            actual = try target.window.size()
        }
        return actual
    }

    /// Apply a global AppKit frame to the window captured when the gesture began.
    /// The initial move and resize, including rollback, run without suspension.
    func place(_ target: WindowResizeTarget, in frame: CGRect,
               zone: WindowPlacementZone? = nil, visibleFrame: CGRect? = nil) async throws -> CGRect {
        guard !frame.isNull, !frame.isInfinite,
              [frame.origin.x, frame.origin.y, frame.maxX, frame.maxY].allSatisfy(\.isFinite),
              frame.size.width >= 1, frame.size.height >= 1,
              frame.size.width <= CGFloat(Int32.max), frame.size.height <= CGFloat(Int32.max)
        else { throw WindowResizeError.invalidSize }
        if target.needsAccessibility && !access.isTrusted { throw WindowResizeError.permissionRequired }
        try Task.checkCancellation()
        guard let window = target.window as? any WindowPlacementWindow else { throw WindowResizeError.notMovable }
        try window.ensureResizable()
        try window.ensureMovable()
        let original = try window.placementFrame()
        if original == frame { return original }
        let start = CGPoint(x: original.minX, y: original.maxY)
        let end = CGPoint(x: frame.minX, y: frame.maxY)
        var actual: CGRect
        do {
            // Migrate to the destination display before asking for its size. A
            // smaller source monitor may otherwise constrain the requested width.
            if start != end { try window.setTopLeft(end) }
            if original.size != frame.size { try window.setSize(frame.size) }
            if try window.topLeft() != end { try window.setTopLeft(end) }
            actual = try window.placementFrame()
        } catch {
            // An AX write can time out after the application has already moved.
            // Attempt each restoration independently on the same retained window.
            try? window.setTopLeft(start)
            try? window.setSize(original.size)
            try? window.setTopLeft(start)
            throw error
        }

        // Some apps publish the resized frame on their next run loop. Stop
        // tracking if its top-left moves independently (e.g. a user drag).
        for delay in [50, 100, 150] {
            if actual == frame { break }
            if zone != nil, visibleFrame != nil, actual.size != original.size, actual.size != frame.size { break }
            try await Task.sleep(for: .milliseconds(delay))
            let updated = try window.placementFrame()
            if updated.minX != actual.minX || updated.maxY != actual.maxY { return updated }
            actual = updated
        }
        guard actual.size != frame.size, let zone, let visibleFrame,
              !visibleFrame.isEmpty, !visibleFrame.isInfinite else { return actual }
        // Terminal cells and minimum sizes can overshoot or undershoot a tile.
        // Preserve its chosen edge with the size the application actually uses.
        let direction = zone.direction
        let x: CGFloat
        switch zone {
        case .top, .bottom: x = (visibleFrame.midX - actual.width / 2).rounded(.down)
        case .right, .topRight, .bottomRight: x = frame.maxX - actual.width
        default: x = frame.minX
        }
        let y = direction.dy < 0 ? frame.minY + actual.height : frame.maxY
        // If the window exceeds even the working area, keep the title bar and
        // the leading edge reachable. The far edges cannot both fit.
        let anchor = CGPoint(x: max(visibleFrame.minX, min(visibleFrame.maxX - actual.width, x)),
                             y: min(visibleFrame.maxY, max(visibleFrame.minY + actual.height, y)))
        guard anchor != CGPoint(x: actual.minX, y: actual.maxY) else { return actual }
        try Task.checkCancellation()
        if target.needsAccessibility && !access.isTrusted { throw WindowResizeError.permissionRequired }
        try window.ensureResizable()
        try window.ensureMovable()
        try window.setTopLeft(anchor)
        // Give a deferred AX position update time to arrive. Never write a
        // second correction if the user moves the window after this write.
        let beforeAlignment = actual
        actual = try window.placementFrame()
        for delay in [50, 100, 150] {
            if actual != beforeAlignment { break }
            try await Task.sleep(for: .milliseconds(delay))
            actual = try window.placementFrame()
        }
        return actual
    }
}

private struct AccessibilityWindowAccess: WindowResizeAccess {
    var isTrusted: Bool { PasteboardWriter.isAccessibilityTrusted }

    func focusedWindow(pid: pid_t) throws -> any WindowResizeWindow {
        if pid == ProcessInfo.processInfo.processIdentifier {
            guard let window = [NSApp.keyWindow, NSApp.mainWindow].compactMap({ $0 }).first(where: {
                $0.isVisible && $0.level == .normal && $0.canBecomeMain && !($0 is NSPanel)
            }) else { throw WindowResizeError.noWindow }
            return LocalResizeWindow(window: window)
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        // An application that doesn't publish AXFocusedWindow may still expose
        // AXMainWindow. Never pick an arbitrary member of its window list.
        for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            guard let value = try optionalAXAttribute(name, of: app),
                  CFGetTypeID(value) == AXUIElementGetTypeID() else { continue }
            let element = value as! AXUIElement
            AXUIElementSetMessagingTimeout(element, 0.5)
            let applicationName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
            return AccessibilityResizeWindow(element: element, applicationName: applicationName)
        }
        throw WindowResizeError.noWindow
    }
}

final class LocalResizeWindow: WindowPlacementWindow {
    let window: NSWindow
    init(window: NSWindow) { self.window = window }
    var title: String { resizeWindowTitle(app: "Unseen", window: window.title) }

    func ensureResizable() throws {
        if window.isMiniaturized { throw WindowResizeError.minimized }
        guard window.isVisible else { throw WindowResizeError.unavailable }
        if window.styleMask.contains(.fullScreen) { throw WindowResizeError.fullScreen }
        guard window.styleMask.contains(.resizable) else { throw WindowResizeError.notResizable }
    }

    func size() throws -> CGSize {
        guard window.isVisible else { throw WindowResizeError.unavailable }
        return window.frame.size
    }

    func setSize(_ size: CGSize) throws {
        let frame = window.frame
        let width = max(window.minSize.width, min(window.maxSize.width, size.width))
        let height = max(window.minSize.height, min(window.maxSize.height, size.height))
        window.setFrame(CGRect(x: frame.minX, y: frame.maxY - height, width: width, height: height),
                        display: true)
    }

    func ensureMovable() throws {
        guard window.isMovable else { throw WindowResizeError.notMovable }
    }

    func topLeft() -> CGPoint { CGPoint(x: window.frame.minX, y: window.frame.maxY) }

    func setTopLeft(_ point: CGPoint) { window.setFrameTopLeftPoint(point) }
}

private final class AccessibilityResizeWindow: WindowPlacementWindow {
    let element: AXUIElement
    let applicationName: String
    init(element: AXUIElement, applicationName: String) {
        self.element = element
        self.applicationName = applicationName
    }

    var title: String {
        let name = (try? optionalAXAttribute(kAXTitleAttribute, of: element)) as? String ?? ""
        return resizeWindowTitle(app: applicationName, window: name)
    }

    func ensureResizable() throws {
        if try optionalAXAttribute("AXFullScreen", of: element) as? Bool == true {
            throw WindowResizeError.fullScreen
        }
        if try optionalAXAttribute(kAXMinimizedAttribute, of: element) as? Bool == true {
            throw WindowResizeError.minimized
        }
        try requireWritable(kAXSizeAttribute, error: .notResizable)
    }

    func ensureMovable() throws { try requireWritable(kAXPositionAttribute, error: .notMovable) }

    private func requireWritable(_ name: String, error: WindowResizeError) throws {
        var writable = DarwinBoolean(false)
        let status = AXUIElementIsAttributeSettable(element, name as CFString, &writable)
        if status == .attributeUnsupported || status == .notImplemented { throw error }
        try checkAX(status)
        guard writable.boolValue else { throw error }
    }

    func topLeft() throws -> CGPoint {
        guard let value = try optionalAXAttribute(kAXPositionAttribute, of: element),
              CFGetTypeID(value) == AXValueGetTypeID() else { throw WindowResizeError.unavailable }
        var location = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &location),
              location.x.isFinite, location.y.isFinite else { throw WindowResizeError.unavailable }
        return try convertPosition(location)
    }

    func setTopLeft(_ point: CGPoint) throws {
        var location = try convertPosition(point)
        guard let value = AXValueCreate(.cgPoint, &location) else { throw WindowResizeError.rejected }
        try checkAX(AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value))
    }

    private func convertPosition(_ point: CGPoint) throws -> CGPoint {
        guard let primary = NSScreen.screens.first else { throw WindowResizeError.unavailable }
        return WindowPlacementCoordinates.flip(point, primaryMaxY: primary.frame.maxY)
    }

    func size() throws -> CGSize {
        guard let value = try optionalAXAttribute(kAXSizeAttribute, of: element),
              CFGetTypeID(value) == AXValueGetTypeID() else { throw WindowResizeError.unavailable }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size),
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0
        else { throw WindowResizeError.unavailable }
        return size
    }

    func setSize(_ size: CGSize) throws {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { throw WindowResizeError.invalidSize }
        try checkAX(AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value))
    }
}

private func resizeWindowTitle(app: String, window: String) -> String {
    if window.isEmpty || window == app { return app }
    return app.isEmpty ? window : "\(app) · \(window)"
}

private func optionalAXAttribute(_ name: String, of element: AXUIElement) throws -> CFTypeRef? {
    var value: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(element, name as CFString, &value)
    if status == .attributeUnsupported || status == .noValue { return nil }
    try checkAX(status)
    return value
}

private func checkAX(_ status: AXError) throws {
    switch status {
    case .success: return
    case .apiDisabled: throw WindowResizeError.permissionRequired
    case .invalidUIElement, .noValue: throw WindowResizeError.unavailable
    case .cannotComplete: throw WindowResizeError.unresponsive
    case .attributeUnsupported, .notImplemented: throw WindowResizeError.notResizable
    default: throw WindowResizeError.rejected
    }
}
