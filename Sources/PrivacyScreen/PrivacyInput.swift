import AppKit
import Carbon.HIToolbox

struct PrivacyInputPolicy {
    static let backupShortcut = HotKeyConfiguration(
        keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey)
    )
    private static let types: [CGEventType] = [
        .keyDown, .keyUp, .flagsChanged, .mouseMoved, .scrollWheel, .tabletPointer, .tabletProximity,
        .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
        .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged
    ]
    static let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }

    let shortcut: HotKeyConfiguration
    private var pendingRelease: UInt32?

    mutating func reset() { pendingRelease = nil }

    // Trigger on release: holding the opening chord cannot immediately close the
    // shield, and the exit key cannot repeat into the restored application.
    mutating func requestsExit(key: UInt32, modifiers: UInt32, down: Bool, repeated: Bool) -> Bool {
        if down {
            let chord = HotKeyConfiguration(keyCode: key, modifiers: modifiers)
            if !repeated, chord == Self.backupShortcut ||
                (chord == shortcut && KeyCodeFormatter.isUsableGlobalHotKey(modifiers)) {
                pendingRelease = key
            }
            return false
        }
        guard key == pendingRelease else { return false }
        pendingRelease = nil
        return true
    }

    // Authentication runs out of process. Never open a general input window
    // while waiting for LocalAuthentication, even if another app takes focus.
    static func isAuthenticationAgent(pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let count = proc_pidpath(pid, &bytes, UInt32(bytes.count))
        guard count > 0 else { return false }
        return isAuthenticationAgent(String(decoding: bytes.prefix(Int(count)), as: UTF8.self))
    }

    static func isAuthenticationAgent(_ path: String) -> Bool {
        path.hasPrefix("/System/Library/Frameworks/LocalAuthentication.framework/") ||
        path.hasPrefix("/System/Library/PrivateFrameworks/LocalAuthenticationUI.framework/") ||
        path.hasPrefix("/System/Library/CoreServices/AuthorizationPromptService.app/") ||
        path.hasPrefix("/System/Library/CoreServices/SecurityAgent.app/")
    }
}

@MainActor
final class PrivacyInput {
    private var policy: PrivacyInputPolicy
    private let exit: @MainActor () -> Void
    private let session = EventFilter()
    private let destination = EventFilter()
    var authenticating = false
    var suspended = false {
        didSet { policy.reset() }
    }
    private var localMonitor: Any?

    init(shortcut: HotKeyConfiguration, exit: @escaping @MainActor () -> Void) {
        policy = PrivacyInputPolicy(shortcut: shortcut)
        self.exit = exit
    }

    func start() -> Bool {
        // The earlier tap prevents global shortcuts, including Carbon commands.
        // Only the later, annotated tap knows the actual destination PID.
        guard AXIsProcessTrusted(), CGPreflightListenEventAccess(),
              destination.install(at: .cgAnnotatedSessionEventTap, allow: { [weak self] _, event in
                  self?.allowDestination(event) ?? true
              }),
              session.install(at: .cgSessionEventTap, allow: { [weak self] type, event in
                  self?.allowSession(type, event) ?? true
              }) else {
            stop()
            return false
        }
        // Secure input or a permission change can prevent a session tap from
        // seeing keys. The key panel can still receive the backup chord locally.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, !suspended else { return event }
            if !authenticating {
                handleKey(UInt32(event.keyCode), flags: event.modifierFlags,
                          down: event.type == .keyDown, repeated: event.isARepeat)
            }
            return nil
        }
        return true
    }

    func stop() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        session.stop()
        destination.stop()
    }

    func allowSession(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard !suspended else { return true }
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
        // Do not interpret text intended for the system prompt. Prevent global
        // app switching and command shortcuts before they reach Carbon.
        if authenticating {
            return destination.enabled && flags.intersection([.command, .control]).isEmpty
        }
        if type == .keyDown || type == .keyUp {
            let key = UInt32(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            // Leave the system lock shortcut to macOS. The destination filter
            // still rejects delivery to a normal application.
            if key == kVK_ANSI_Q && KeyCodeFormatter.carbonModifiers(from: flags) == UInt32(cmdKey | controlKey) {
                return true
            }
            handleKey(key, flags: flags, down: type == .keyDown,
                      repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        }
        return false
    }

    private func handleKey(_ key: UInt32, flags: NSEvent.ModifierFlags, down: Bool, repeated: Bool) {
        if policy.requestsExit(key: key, modifiers: KeyCodeFormatter.carbonModifiers(from: flags),
                               down: down, repeated: repeated) {
            DispatchQueue.main.async { [weak self] in self?.exit() }
        }
    }

    func allowDestination(_ event: CGEvent) -> Bool {
        guard !suspended else { return true }
        guard authenticating else { return false }
        let pid = pid_t(truncatingIfNeeded: event.getIntegerValueField(.eventTargetUnixProcessID))
        return PrivacyInputPolicy.isAuthenticationAgent(pid: pid)
    }
}

/// Both sources live on the main run loop. The controller invalidates them
/// before releasing their callback contexts, including on partial startup.
@MainActor
private final class EventFilter {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var allow: ((CGEventType, CGEvent) -> Bool)?
    var enabled: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func install(at location: CGEventTapLocation, allow: @escaping (CGEventType, CGEvent) -> Bool) -> Bool {
        guard let tap = CGEvent.tapCreate(
            tap: location, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: PrivacyInputPolicy.mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let pass = MainActor.assumeIsolated {
                    let filter = Unmanaged<EventFilter>.fromOpaque(context).takeUnretainedValue()
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        if let tap = filter.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                        return true
                    }
                    return filter.allow?(type, event) ?? true
                }
                return pass ? Unmanaged.passUnretained(event) : nil
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        self.tap = tap
        self.source = source
        self.allow = allow
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return enabled
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        allow = nil
    }
}
