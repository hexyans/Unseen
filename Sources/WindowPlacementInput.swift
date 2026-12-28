import AppKit
import Carbon.HIToolbox

enum WindowPlacementInputEvent: Equatable {
    case pointerMoved, click, cycle, confirm, cancel
}

@MainActor
final class WindowPlacementInput: NSObject, NSWindowDelegate {
    private var panels: [WindowPlacementInputPanel] = []
    private var handler: ((WindowPlacementInputEvent) -> Void)?
    private var keyMonitor: Any?
    private var timer: Timer?
    private var lastPointer: CGPoint?
    private var foregroundPID: pid_t?

    func start(capturesInput: Bool, onEvent: @escaping (WindowPlacementInputEvent) -> Void) {
        stop()
        let screens = NSScreen.screens
        guard !screens.isEmpty else { onEvent(.cancel); return }
        handler = onEvent
        let pointer = NSEvent.mouseLocation
        lastPointer = pointer
        foregroundPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if capturesInput { installPanels(on: screens, pointer: pointer) }

        // Sample movement without taking focus during a Control hold. In an
        // interactive session the timer also covers gaps between input panels.
        let clock = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.samplePointer() }
        }
        clock.tolerance = 0.003
        RunLoop.main.add(clock, forMode: .common)
        timer = clock

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(environmentChanged(_:)), name: name, object: nil)
        }
        workspace.addObserver(self, selector: #selector(applicationChanged(_:)),
                              name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func installPanels(on screens: [NSScreen], pointer: CGPoint) {
        for screen in screens {
            let panel = WindowPlacementInputPanel(screenFrame: screen.frame)
            panel.delegate = self
            panel.handler = { [weak self] event in
                if event == .pointerMoved { self?.samplePointer() } else { self?.handler?(event) }
            }
            panels.append(panel)
            panel.orderFrontRegardless()
        }
        let keyPanel = DisplayCoordinates.screen(at: pointer, in: panels, frame: \.frame) ?? panels.first
        keyPanel?.makeKey()

        // Catch modified Tab/Return before AppKit tries the front application's menu.
        // Keyboard traffic for any other window is left in its original responder chain.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  let panel = self.panels.first(where: { $0 === event.window || (event.window == nil && $0.isKeyWindow) }),
                  panel.handleKey(event) else { return event }
            return nil
        }
    }

    func stop() {
        handler = nil
        timer?.invalidate()
        timer = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for panel in panels {
            panel.delegate = nil
            panel.handler = nil
            panel.orderOut(nil)
        }
        panels.removeAll()
        lastPointer = nil
        foregroundPID = nil
    }

    private func samplePointer() {
        let point = NSEvent.mouseLocation
        guard lastPointer != point else { return }
        lastPointer = point
        handler?(.pointerMoved)
    }

    @objc private func environmentChanged(_ notification: Notification) { handler?(.cancel) }

    @objc private func applicationChanged(_ notification: Notification) {
        guard let foregroundPID,
              let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != foregroundPID else { return }
        handler?(.cancel)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let resigned = notification.object as? WindowPlacementInputPanel else { return }
        // A cross-display click can move key status between this session's panels.
        // Wait for AppKit to finish transferring focus before deciding to cancel.
        DispatchQueue.main.async { [weak self, weak resigned] in
            guard let self, let resigned, self.panels.contains(where: { $0 === resigned }),
                  !self.panels.contains(where: { $0.isKeyWindow }) else { return }
            self.handler?(.cancel)
        }
    }
}

final class WindowPlacementInputPanel: NSPanel {
    var handler: ((WindowPlacementInputEvent) -> Void)?
    private var mouseButtonDown: Int?

    init(screenFrame: CGRect) {
        super.init(contentRect: screenFrame, styleMask: [.nonactivatingPanel, .borderless],
                   backing: .buffered, defer: true)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
        isOpaque = false
        // WindowServer hit-tests through fully transparent pixels. A faint fill
        // captures this gesture without clicking a control on the target window.
        backgroundColor = NSColor.black.withAlphaComponent(0.012)
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        acceptsMouseMovedEvents = true
        title = "快捷放置窗口"
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func handleKey(_ event: NSEvent) -> Bool {
        let action: WindowPlacementInputEvent
        switch Int(event.keyCode) {
        case kVK_Tab: action = .cycle
        case kVK_Return, kVK_ANSI_KeypadEnter: action = .confirm
        case kVK_Escape: action = .cancel
        default:
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard modifiers == .command, [".", "w"].contains(event.charactersIgnoringModifiers?.lowercased())
            else { return false }
            action = .cancel
        }
        if !event.isARepeat { handler?(action) }
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
            handler?(.pointerMoved)
        case .leftMouseDown, .rightMouseDown:
            mouseButtonDown = event.buttonNumber
        case .leftMouseUp, .rightMouseUp:
            // The mouse-up that dismissed the status menu did not begin a selection.
            guard mouseButtonDown == event.buttonNumber else { return }
            mouseButtonDown = nil
            handler?(event.type == .leftMouseUp ? .click : .cancel)
        default: super.sendEvent(event)
        }
    }

    override func cancelOperation(_ sender: Any?) { handler?(.cancel) }
    override func performClose(_ sender: Any?) { handler?(.cancel) }
}
