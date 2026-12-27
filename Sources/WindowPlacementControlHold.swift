import AppKit
import Carbon.HIToolbox

/// A Control tap or chord remains ordinary input. Only a sustained, uninterrupted
/// hold starts placement. After a chord, wait for both Control keys to be up.
@MainActor
final class WindowPlacementControlHold {
    private enum Phase { case idle, pending, active, suppressed }
    private var phase = Phase.idle
    private var timer: Timer?
    private var ordinaryKeysDown = 0
    private let held: HeldHotKey

    init(_ held: HeldHotKey) { self.held = held }

    func receive(_ type: CGEventType, flags: CGEventFlags, modifierCode: Int = 0,
                 mouseDown: Bool = false, isRepeat: Bool = false) {
        // Only the number of held keys matters, never the characters being typed.
        if type == .keyDown && !isRepeat { ordinaryKeysDown += 1 }
        if type == .keyUp { ordinaryKeysDown = max(0, ordinaryKeysDown - 1) }
        let control = flags.contains(.maskControl)
        if type == .flagsChanged {
            let otherModifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskSecondaryFn]
            flagsChanged(controlDown: control,
                         controlKeyChanged: modifierCode == kVK_Control || modifierCode == kVK_RightControl,
                         otherInputDown: mouseDown || ordinaryKeysDown > 0 || !flags.intersection(otherModifiers).isEmpty)
        } else if control { suppress() }
    }

    func reset(controlDown: Bool) {
        suppress()
        ordinaryKeysDown = 0
        if !controlDown { phase = .idle }
    }

    private func flagsChanged(controlDown: Bool, controlKeyChanged: Bool, otherInputDown: Bool) {
        guard controlDown else {
            let shouldCommit = phase == .active && !otherInputDown
            timer?.invalidate()
            timer = nil
            phase = .idle
            if shouldCommit { held.receive(pressed: false) } else { held.cancel() }
            return
        }
        // The Control flag stays set until both keys are released. A second
        // transition during the same hold cancels even an active preview.
        if otherInputDown || !controlKeyChanged || phase != .idle {
            suppress()
        } else {
            phase = .pending
            let timer = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.beginPendingHold() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func beginPendingHold() {
        guard phase == .pending else { return }
        timer?.invalidate()
        timer = nil
        phase = .active
        held.receive(pressed: true)
    }

    func suppress() {
        timer?.invalidate()
        timer = nil
        phase = .suppressed
        held.cancel()
    }
}

/// Observe the original events at the session tap. The callback always returns
/// them unchanged, and an active Control-only preview never takes key focus.
@MainActor
final class WindowPlacementControlMonitor {
    private let gesture: WindowPlacementControlHold
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var recording = false

    init(held: HeldHotKey) { gesture = WindowPlacementControlHold(held) }

    func start() -> Bool {
        // Moving another app's window already requires this grant. Check it
        // silently so launch and settings changes cannot trigger a TCC prompt.
        guard AXIsProcessTrusted(), CGPreflightListenEventAccess() else { return false }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .keyUp, .leftMouseDown, .rightMouseDown,
                                    .otherMouseDown, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .listenOnly, eventsOfInterest: mask,
                                          callback: { _, type, event, context in
            if let context {
                // The source is installed only on the main run loop.
                MainActor.assumeIsolated {
                    Unmanaged<WindowPlacementControlMonitor>.fromOpaque(context)
                        .takeUnretainedValue().receive(type, event)
                }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        self.tap = tap
        self.source = source
        gesture.reset(controlDown: CGEventSource.flagsState(.combinedSessionState).contains(.maskControl))
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        gesture.suppress()
    }

    func setRecording(_ recording: Bool) {
        self.recording = recording
        gesture.reset(controlDown: recording || CGEventSource.flagsState(.combinedSessionState).contains(.maskControl))
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // A missed release must never commit an old selection.
            gesture.reset(controlDown: CGEventSource.flagsState(.combinedSessionState).contains(.maskControl))
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard !recording else { return }
        let code = type == .flagsChanged ? Int(event.getIntegerValueField(.keyboardEventKeycode)) : 0
        gesture.receive(type, flags: event.flags, modifierCode: code,
                        mouseDown: type == .flagsChanged && NSEvent.pressedMouseButtons != 0,
                        isRepeat: type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
    }
}
