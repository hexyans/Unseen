import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Everything that can go wrong between "the user confirmed a rectangle" and
/// actual pixels. The messages are user-facing; the capture page shows them
/// verbatim, so they must say what to do next.
enum CaptureError: LocalizedError {
    case screenRecordingDenied
    case noDisplay
    case windowNotFound
    case windowOwnerChanged
    case pinFailed
    case encodingFailed
    case shareableContentUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .screenRecordingDenied:
            return "还没有屏幕录制权限。请到 系统设置 → 隐私与安全性 → 屏幕录制 中勾选「Unseen」，然后重新启动本 App。"
        case .noDisplay:
            return "找不到要截取的显示器。"
        case .windowNotFound:
            return "窗口已经关闭或不再可截取。"
        case .windowOwnerChanged:
            return "所选窗口已更换所属应用，请重新选择窗口。"
        case .pinFailed:
            return "钉图失败，无法创建浮动窗口。"
        case .encodingFailed:
            return "图片编码失败，无法保存。"
        case .shareableContentUnavailable(let detail):
            return "无法读取屏幕内容：\(detail)"
        }
    }
}

/// One captured frame plus the scale factor that maps its pixels to points.
struct CapturedScreenshot: Sendable {
    enum Contour: Sendable {
        case region
        case nativeWindow
        case windowFromDisplay
    }

    let image: CGImage
    /// Pixels per point of the display the frame came from.
    let scale: CGFloat
    let contour: Contour

    init(image: CGImage, scale: CGFloat, contour: Contour = .region) {
        self.image = image
        self.scale = scale
        self.contour = contour
    }

    /// Logical (point) size — what the size indicator showed before the shot.
    var pointSize: CGSize {
        CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }

    /// `NSImage` at point size, so copying it to the pasteboard preserves the
    /// "300 × 200" the user selected instead of the 2× pixel dimensions.
    var nsImage: NSImage {
        NSImage(cgImage: image, size: pointSize)
    }
}

/// Quartz can recycle a window number between a click and the pixel read.
struct WindowIdentity: Equatable, Sendable {
    let id: CGWindowID
    let ownerPID: pid_t
}

/// The isolated front window as it looked before the selection overlay took focus.
struct FrozenWindow {
    let identity: WindowIdentity
    let frame: CGRect
    let shot: CapturedScreenshot

    func image(for target: WindowIdentity, in frame: CGRect) -> CapturedScreenshot? {
        let pixel = 1 / shot.scale
        guard target.id == identity.id,
              !ScreenCapture.ownerChanged(from: target.ownerPID, to: identity.ownerPID),
              abs(frame.minX - self.frame.minX) <= pixel,
              abs(frame.minY - self.frame.minY) <= pixel,
              abs(frame.maxX - self.frame.maxX) <= pixel,
              abs(frame.maxY - self.frame.maxY) <= pixel else { return nil }
        return shot
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (deviceDescription[key] as? NSNumber)?.uint32Value ?? 0
    }
}

/// Pixel acquisition through ScreenCaptureKit.
///
/// Only this type talks to ScreenCaptureKit. The overlay never captures; the
/// coordinator never knows about `SCDisplay`. Keeping the mapping between
/// AppKit's bottom-left screen coordinates and ScreenCaptureKit's top-left
/// display coordinates in one file is what stops the two conventions from
/// leaking into selection geometry.
@MainActor
enum ScreenCapture {
    // MARK: - Permission

    static var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Shows the system prompt the first time; afterwards it only reports the
    /// current state. The app may need a relaunch before the grant takes
    /// effect, which the error message says.
    @discardableResult
    static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func openScreenRecordingSettings() {
        let url = URL(
            string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture"
        )
        if let url {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Window exclusion

    /// Windows that must never appear in a screenshot, even when the caller
    /// asked to include own windows (the camera picture-in-picture is the
    /// reason this exists: it is deliberately visible on screen while the
    /// overlay is being used).
    ///
    /// Pinned images and the history panel are *not* registered here — those
    /// are content the user may legitimately want in a shot.
    private(set) static var excludedWindowNumbers: Set<CGWindowID> = []

    static func excludeWindow(_ windowNumber: Int) {
        guard windowNumber > 0 else { return }
        excludedWindowNumbers.insert(CGWindowID(windowNumber))
    }

    static func includeWindow(_ windowNumber: Int) {
        guard windowNumber > 0 else { return }
        excludedWindowNumbers.remove(CGWindowID(windowNumber))
    }

    // MARK: - Area / full screen

    /// Capture a global, bottom-left AppKit rectangle from one screen.
    ///
    /// The caller (the overlay controller) guarantees the rectangle is inside
    /// `screen.frame`; this method intersects defensively anyway.
    /// - Parameter excludingOwnWindows: omit every window owned by this process.
    /// - Parameter excludingWindowIDs: extra windows to leave out of the frame.
    ///   Scrolling capture passes the auxiliary windows an app keeps pinned in
    ///   front of its page (a translate bubble, a floating toolbar): they do
    ///   not scroll with the page and would otherwise defeat the overlap
    ///   search on every frame.
    static func captureArea(
        _ globalRect: CGRect,
        on screen: NSScreen,
        includeCursor: Bool,
        excludingOwnWindows: Bool = false,
        excludingWindowIDs: Set<CGWindowID> = []
    ) async throws -> CapturedScreenshot {
        let request = try await prepareArea(
            globalRect, on: screen, includeCursor: includeCursor,
            excludingOwnWindows: excludingOwnWindows, excludingWindowIDs: excludingWindowIDs
        )
        return try await request.capture()
    }

    /// A scroll session can sample the same crop without rediscovering every window per frame.
    struct AreaRequest {
        let filter: SCContentFilter
        let configuration: SCStreamConfiguration
        let crop: CGRect
        let scale: CGFloat

        @MainActor func capture() async throws -> CapturedScreenshot {
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: configuration
            )
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            if crop != bounds, bounds.contains(crop), let exact = image.cropping(to: crop) {
                return CapturedScreenshot(image: exact, scale: scale)
            }
            return CapturedScreenshot(image: image, scale: scale)
        }
    }

    static func prepareArea(
        _ globalRect: CGRect, on screen: NSScreen, includeCursor: Bool,
        excludingOwnWindows: Bool, excludingWindowIDs: Set<CGWindowID>,
        includingOwnWindowNumbers: Set<Int> = [], includeOffscreenWindowsInFilter: Bool = false
    ) async throws -> AreaRequest {
        let content = try await shareableContent(onScreenWindowsOnly: !includeOffscreenWindowsInFilter)
        return try prepareArea(globalRect, on: screen, includeCursor: includeCursor,
                               excludingOwnWindows: excludingOwnWindows, excludingWindowIDs: excludingWindowIDs,
                               includingOwnWindowNumbers: includingOwnWindowNumbers, content: content)
    }

    /// Snap an AppKit selection to image pixels, measured from the image's top left.
    /// The live reader and the frozen snapshot share these edge and clipping rules.
    nonisolated static func pixelRect(for rect: CGRect, in frame: CGRect, pixelSize: CGSize) -> CGRect? {
        let clipped = rect.intersection(frame)
        guard !clipped.isEmpty, !frame.isEmpty, pixelSize.width >= 1, pixelSize.height >= 1 else { return nil }
        let scaleX = pixelSize.width / frame.width
        let scaleY = pixelSize.height / frame.height
        let left = min(((clipped.minX - frame.minX) * scaleX).rounded(), pixelSize.width - 1)
        let top = min(((frame.maxY - clipped.maxY) * scaleY).rounded(), pixelSize.height - 1)
        let right = max(left + 1, ((clipped.maxX - frame.minX) * scaleX).rounded())
        let bottom = max(top + 1, ((frame.maxY - clipped.minY) * scaleY).rounded())
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private static func prepareArea(
        _ globalRect: CGRect, on screen: NSScreen, includeCursor: Bool,
        excludingOwnWindows: Bool, excludingWindowIDs: Set<CGWindowID>,
        includingOwnWindowNumbers: Set<Int>, content: SCShareableContent
    ) throws -> AreaRequest {
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
            throw CaptureError.noDisplay
        }

        let scale = screen.backingScaleFactor
        let pixelSize = CGSize(width: (screen.frame.width * scale).rounded(),
                               height: (screen.frame.height * scale).rounded())
        guard let pixels = pixelRect(for: globalRect, in: screen.frame, pixelSize: pixelSize) else {
            throw CaptureError.noDisplay
        }

        // Ask for a whole-*point* rectangle that contains those pixels.
        //
        // Even a pixel-aligned fractional `sourceRect` (100.5 pt on a 2×
        // display) is resampled by ScreenCaptureKit — only whole points come
        // back 1:1. The request is grown outward to the next whole point, which
        // adds at most one point per edge, and the crop below cuts that sliver
        // off again without any filtering.
        let requestLeft = (pixels.minX / scale).rounded(.down) * scale
        let requestTop = (pixels.minY / scale).rounded(.down) * scale
        let requestRight = min(pixelSize.width, (pixels.maxX / scale).rounded(.up) * scale)
        let requestBottom = min(pixelSize.height, (pixels.maxY / scale).rounded(.up) * scale)
        let requestWidth = max(1, Int(requestRight - requestLeft))
        let requestHeight = max(1, Int(requestBottom - requestTop))

        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(
            x: requestLeft / scale,
            y: requestTop / scale,
            width: CGFloat(requestWidth) / scale,
            height: CGFloat(requestHeight) / scale
        )
        configuration.width = requestWidth
        configuration.height = requestHeight
        configuration.showsCursor = includeCursor
        configuration.captureResolution = .best

        let explicitExclusions = excludedWindowNumbers.union(excludingWindowIDs)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedWindows = content.windows.filter { window in
            explicitExclusions.contains(window.windowID) || (excludingOwnWindows && OwnWindowCapture.isCaptureChrome(
                windowNumber: window.windowID,
                ownerPID: window.owningApplication?.processID,
                ownPID: ownPID,
                capturable: includingOwnWindowNumbers
            ))
        }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        let cropRect = pixels.offsetBy(dx: -requestLeft, dy: -requestTop)
        return AreaRequest(filter: filter, configuration: configuration, crop: cropRect, scale: scale)
    }

    static func captureFullScreen(
        _ screen: NSScreen,
        includeCursor: Bool
    ) async throws -> CapturedScreenshot {
        try await captureArea(screen.frame, on: screen, includeCursor: includeCursor)
    }

    /// Freeze the desktop and its front window before the overlay takes keyboard focus.
    /// The window gets an isolated image so its native corners and transparency survive.
    static func captureOverlaySnapshot(
        _ screens: [NSScreen], includeCursor: Bool, preservesForegroundWindow: Bool
    ) async -> (displays: [CGDirectDisplayID: CapturedScreenshot], window: FrozenWindow?) {
        let foreground = preservesForegroundWindow ? foregroundWindowCandidate() : nil
        let content: SCShareableContent
        do {
            content = try await shareableContent()
        } catch {
            DebugLog.log("overlay: display enumeration failed: \(error.localizedDescription)")
            return ([:], nil)
        }
        let window = Task { @MainActor in
            await freezeWindow(foreground, in: content, includeCursor: includeCursor)
        }
        let pending = screens.map { screen in
            Task { @MainActor () -> (CGDirectDisplayID, CapturedScreenshot)? in
                do {
                    let request = try prepareArea(screen.frame, on: screen, includeCursor: includeCursor,
                                                  excludingOwnWindows: false, excludingWindowIDs: [],
                                                  includingOwnWindowNumbers: [], content: content)
                    return (screen.displayID, try await request.capture())
                } catch {
                    DebugLog.log("overlay: snapshot failed on \(screen.localizedName): \(error.localizedDescription)")
                    return nil
                }
            }
        }
        var result: [CGDirectDisplayID: CapturedScreenshot] = [:]
        for capture in pending {
            if let (display, shot) = await capture.value { result[display] = shot }
        }
        return (result, await window.value)
    }

    // MARK: - Window

    nonisolated static func ownerChanged(from expected: pid_t?, to current: pid_t?) -> Bool {
        // Quartz can omit the owner (represented by zero in the instant
        // picker), and ScreenCaptureKit has no owning app for some windows.
        guard let expected, expected != 0, let current else { return false }
        return current != expected
    }

    /// Use the owner of this exact shareable window before reading either
    /// a foreground snapshot or the later confirmed selection.
    static func checkedWindowShot(
        expected: pid_t?, current: pid_t?, read: () async throws -> CapturedScreenshot
    ) async throws -> CapturedScreenshot {
        try Task.checkCancellation()
        if ownerChanged(from: expected, to: current) { throw CaptureError.windowOwnerChanged }
        let shot = try await read()
        try Task.checkCancellation()
        return shot
    }

    static func captureWindow(
        _ windowID: CGWindowID,
        expectedOwnerPID: pid_t? = nil,
        includeCursor: Bool = false
    ) async throws -> CapturedScreenshot {
        try Task.checkCancellation()
        let content = try await shareableContent()
        try Task.checkCancellation()
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureError.windowNotFound
        }
        return try await checkedWindowShot(expected: expectedOwnerPID, current: window.owningApplication?.processID) {
            try await captureWindow(window, includeCursor: includeCursor)
        }
    }

    private static func foregroundWindowCandidate() -> WindowCandidate? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let capturable = OwnWindowCapture.capturableWindowNumbers
        return instantWindowStack().candidates.first {
            $0.ownerPID == pid && $0.layer == NSWindow.Level.normal.rawValue && !$0.bounds.isEmpty
                && (!$0.isOwnedBySelf || capturable.contains($0.windowNumber))
        }
    }

    private static func freezeWindow(
        _ candidate: WindowCandidate?, in content: SCShareableContent, includeCursor: Bool
    ) async -> FrozenWindow? {
        guard let candidate,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == candidate.ownerPID,
              let window = content.windows.first(where: { $0.windowID == CGWindowID(candidate.windowNumber) }),
              let shot = try? await checkedWindowShot(
                  expected: candidate.ownerPID, current: window.owningApplication?.processID,
                  read: { try await captureWindow(window, includeCursor: includeCursor) }
              ),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == candidate.ownerPID else { return nil }
        let pixel = 1 / shot.scale
        guard abs(shot.pointSize.width - candidate.bounds.width) <= pixel,
              abs(shot.pointSize.height - candidate.bounds.height) <= pixel else { return nil }
        let identity = WindowIdentity(id: window.windowID, ownerPID: candidate.ownerPID)
        return FrozenWindow(identity: identity, frame: candidate.bounds, shot: shot)
    }

    private static func captureWindow(_ window: SCWindow, includeCursor: Bool) async throws -> CapturedScreenshot {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        // A window's centre may be in a gap between displays of different scales.
        let nativeScale = CGFloat(filter.pointPixelScale)
        let scale = nativeScale.isFinite && nativeScale > 0 ? nativeScale : screenScale(forQuartzFrame: window.frame)
        let configuration = try windowConfiguration(size: window.frame.size, scale: scale, includeCursor: includeCursor)
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return CapturedScreenshot(image: image, scale: scale,
                                  contour: windowContour(for: image, configuration: configuration))
    }

    static func windowConfiguration(size: CGSize, scale: CGFloat, includeCursor: Bool) throws -> SCStreamConfiguration {
        guard scale > 0, size.width > 0, size.height > 0,
              let width = Int(exactly: (size.width * scale).rounded()),
              let height = Int(exactly: (size.height * scale).rounded())
        else { throw CaptureError.windowNotFound }
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, width)
        configuration.height = max(1, height)
        configuration.showsCursor = includeCursor
        // Isolate the entire window, preserving its alpha even when it straddles a display edge.
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.backgroundColor = CGColor.clear
        configuration.shouldBeOpaque = false
        configuration.ignoreGlobalClipSingleWindow = true
        configuration.ignoreShadowsSingleWindow = true
        if #available(macOS 14.2, *) { configuration.includeChildWindows = false }
        configuration.captureResolution = .best
        return configuration
    }

    static func windowContour(for image: CGImage, configuration: SCStreamConfiguration? = nil)
        -> CapturedScreenshot.Contour {
        // A native, cursorless window can be square. Retain its corners when the
        // isolated capture matches the requested frame to within one pixel.
        if let configuration, !configuration.showsCursor,
           abs(image.width - configuration.width) <= 1, abs(image.height - configuration.height) <= 1 {
            return .nativeWindow
        }
        // Composited or resized captures can have a solid matte at all four corners.
        guard let sample = CGContext(data: nil, width: 4, height: 1, bitsPerComponent: 8,
                                     bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = sample.data?.assumingMemoryBound(to: UInt8.self)
        else { return .nativeWindow }
        let corners = [(0, 0), (image.width - 1, 0), (0, image.height - 1), (image.width - 1, image.height - 1)]
        for (index, corner) in corners.enumerated() {
            guard let pixel = image.cropping(to: CGRect(x: corner.0, y: corner.1, width: 1, height: 1))
            else { return .nativeWindow }
            sample.draw(pixel, in: CGRect(x: index, y: 0, width: 1, height: 1))
        }
        return corners.indices.allSatisfy { bytes[$0 * 4 + 3] >= 250 } ? .windowFromDisplay : .nativeWindow
    }

    // MARK: - Instant window picker

    /// Front-to-back windows and hit-test geometry for one instant capture.
    struct WindowStack: Sendable {
        let candidates: [WindowCandidate]
        let hitPoint: CGPoint
        let ownPID: pid_t
        /// Height of the screen the pointer is on — the binary uses it for the
        /// LyricsX / HazeOver full-screen-helper tests.
        let screenHeight: CGFloat

        @MainActor
        func pick(
            ownCapturableWindowNumbers: Set<Int> = OwnWindowCapture.capturableWindowNumbers,
            probe: (WindowCandidate) -> WindowContentProbe
        ) -> WindowPickOutcome {
            WindowPicker.pick(at: hitPoint, candidates: candidates, ownPID: ownPID,
                              ownCapturableWindowNumbers: ownCapturableWindowNumbers,
                              screenHeight: screenHeight, probe: probe)
        }

        @MainActor
        func pick(ownCapturableWindowNumbers: Set<Int> = OwnWindowCapture.capturableWindowNumbers) async
            -> WindowPickOutcome {
            let search = WindowPicker.Search(at: hitPoint, candidates: candidates, ownPID: ownPID,
                                             ownCapturableWindowNumbers: ownCapturableWindowNumbers,
                                             screenHeight: screenHeight)
            return await search.resolve(using: ScreenCapture.makeWindowProbe())
                ?? WindowPickOutcome(pick: nil, rows: [])
        }
    }

    /// The on-screen window stack for `WindowPicker`, front-most first.
    ///
    /// This uses `CGWindowListCopyWindowInfo` rather than ScreenCaptureKit:
    /// it is synchronous, returns the exact z-order the window server uses and
    /// needs no SCShareableContent round-trip before the hit test (the pixels
    /// are still acquired through ScreenCaptureKit afterwards).
    ///
    /// The list is **not** pre-filtered the way the old implementation did.
    /// iShot walks every on-screen window and decides per window, which is what
    /// lets layered tool windows (layer ≥ 1) be captured at all; hiding them at
    /// the data source is what made the picker return "no window" over real
    /// apps. Filtering now lives in `WindowPicker.pick`, which also records why
    /// each window lost.
    ///
    /// Quartz frames are top-left relative to the primary display; the result
    /// is converted to AppKit global bottom-left points so it can be compared
    /// with `NSEvent.mouseLocation`.
    @MainActor
    static func instantWindowStack(
        at point: CGPoint = NSEvent.mouseLocation,
        candidates: [WindowCandidate]? = nil,
        screens: [CGRect] = NSScreen.screens.map(\.frame),
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> WindowStack {
        // A delayed capture must classify helper windows on the display where
        // the gesture began, even if the pointer has since crossed to another.
        let screen = DisplayCoordinates.screen(at: point, in: screens, frame: \.self)
        // Window bounds are half-open. Only sample inward on an outer edge
        // after shared boundaries have been assigned to the adjacent display.
        var hitPoint = point
        if let screen {
            if point.x == screen.maxX { hitPoint.x = point.x.nextDown }
            if point.y == screen.maxY { hitPoint.y = point.y.nextDown }
        }
        if let candidates {
            return WindowStack(candidates: candidates, hitPoint: hitPoint, ownPID: ownPID,
                               screenHeight: screen?.height ?? screens.first?.height ?? 0)
        }
        guard let raw = WindowList.read() else {
            DebugLog.log("window-stack: CGWindowListCopyWindowInfo returned nothing")
            return WindowStack(candidates: [], hitPoint: hitPoint, ownPID: ownPID, screenHeight: 0)
        }
        return WindowStack(
            candidates: WindowList.candidates(from: raw, primaryMaxY: screens.first?.maxY ?? 0, ownPID: ownPID),
            hitPoint: hitPoint, ownPID: ownPID, screenHeight: screen?.height ?? NSScreen.main?.frame.height ?? 0
        )
    }

    /// Start a fresh identity check for each click or instant capture.
    static func makeWindowProbe() -> @MainActor (WindowCandidate) async -> WindowContentProbe {
        let probe = WindowProbe()
        return { await probe.measure($0) }
    }

    /// One sequential search shares one lazily loaded snapshot. No SCK window
    /// or owner survives into the next search, even if Quartz reuses its ID.
    @MainActor
    final class WindowProbe {
        struct Window {
            let ownerPID: pid_t?
            let size: CGSize
            let image: @MainActor () async -> CGImage?
        }

        private var windows: [CGWindowID: Window]?

        nonisolated init() {}

        nonisolated func measure(_ candidate: WindowCandidate) async -> WindowContentProbe {
            guard !Task.isCancelled, CGPreflightScreenCaptureAccess() else { return .unavailable }
            return await probe(candidate, load: Self.availableWindows)
        }

        func probe(_ candidate: WindowCandidate, load: @MainActor () async -> [CGWindowID: Window]) async
            -> WindowContentProbe {
            guard let id = CGWindowID(exactly: candidate.windowNumber), id > 0, !Task.isCancelled else {
                return .unavailable
            }
            if windows == nil { windows = await load() }
            guard !Task.isCancelled, let window = windows?[id] else { return .unavailable }
            if ScreenCapture.ownerChanged(from: candidate.ownerPID, to: window.ownerPID) {
                return .identityChanged
            }
            // SCK and the picker use different origins. Compare only sizes.
            guard abs(window.size.width - candidate.bounds.width) <= 1,
                  abs(window.size.height - candidate.bounds.height) <= 1 else { return .sizeChanged }
            return await probeResult(for: candidate, image: window.image())
        }

        private static func availableWindows() async -> [CGWindowID: Window] {
            // Do not use shareableContent() here. A hover must never request access.
            guard !Task.isCancelled,
                  let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  !Task.isCancelled else { return [:] }
            var windows: [CGWindowID: Window] = [:]
            for window in content.windows {
                windows[window.windowID] = Window(ownerPID: window.owningApplication?.processID, size: window.frame.size) {
                    try? await captureWindow(window, includeCursor: false).image
                }
            }
            return windows
        }
    }

    nonisolated static func probeResult(for candidate: WindowCandidate, image: CGImage?) async -> WindowContentProbe {
        guard !Task.isCancelled, let image else { return .unavailable }
        let rect = WindowContentMeasure.contentRect(of: image, in: candidate.bounds)
        guard rect.width >= 1, rect.height >= 1 else { return .empty }
        return .content(rect)
    }

    // MARK: - Streaming lookup

    /// Snapshot the recording chrome after the indicator and selector are visible.
    static func recordingDisplay(
        matching screen: NSScreen
    ) async throws -> (display: SCDisplay, excludedWindows: [SCWindow]) {
        let content = try await shareableContent()
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
            throw CaptureError.noDisplay
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let mainWindows = OwnWindowCapture.capturableWindowNumbers
        let cameraWindows = CameraOverlayRegistry.activeWindowNumbers
        let excluded = content.windows.filter {
            OwnWindowCapture.isRecordingChrome(
                windowNumber: $0.windowID, ownerPID: $0.owningApplication?.processID,
                ownPID: ownPID, mainWindows: mainWindows, cameraWindows: cameraWindows
            )
        }
        return (display, excluded)
    }

    // MARK: - Shared plumbing

    private static func shareableContent(onScreenWindowsOnly: Bool = true) async throws -> SCShareableContent {
        guard hasScreenRecordingPermission || requestScreenRecordingPermission() else {
            throw CaptureError.screenRecordingDenied
        }
        do {
            return try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: onScreenWindowsOnly
            )
        } catch {
            throw CaptureError.shareableContentUnavailable(error.localizedDescription)
        }
    }

    /// Which display a Quartz (top-left) window frame sits on, and its scale.
    private static func screenScale(forQuartzFrame frame: CGRect) -> CGFloat {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let centre = DisplayCoordinates.flip(CGPoint(x: frame.midX, y: frame.midY), primaryMaxY: primaryHeight)
        let screen = NSScreen.screens.first { $0.frame.contains(centre) } ?? NSScreen.main
        return screen?.backingScaleFactor ?? 2
    }
}
