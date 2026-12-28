import AppKit
import Carbon.HIToolbox
import LocalAuthentication

/// Keep recording and capture HUDs alive. Changing their level prevents an
/// elapsed-time update from putting them in front of the system dialog again.
@MainActor
struct PrivacyPromptWindows {
    private var levels: [NSWindow: NSWindow.Level] = [:]

    mutating func lower(_ window: NSWindow, below layer: Int) {
        guard !(window is PrivacyPanel), window.level.rawValue >= layer else { return }
        if levels[window] == nil { levels[window] = window.level }
        window.level = .init(rawValue: layer - 1)
    }

    mutating func restore() {
        for (window, level) in levels { window.level = level }
        levels.removeAll()
    }
}

@MainActor
final class PrivacyScreenController: NSObject {
    enum StartError: LocalizedError {
        case unavailable, input, secureInput, authentication

        var errorDescription: String? {
            switch self {
            case .unavailable: "请在显示器可用时重试。"
            case .secureInput: "其他应用正在使用安全键盘输入。请先离开密码框或结束安全输入，然后重试。"
            case .input: "无法拦截键鼠输入。请在系统设置中允许 Unseen 使用辅助功能，并检查输入监控权限。"
            case .authentication: "Mac 目前无法验证身份。请检查系统登录密码或触控 ID 设置后重试。"
            }
        }
    }

    private var session: PrivacySession?
    private var input: PrivacyInput?
    private var panels: [CGDirectDisplayID: PrivacyPanel] = [:]
    let wallpapers = PrivacyWallpaperCache()
    private var selection = PrivacyWallpaper.automatic
    private var previousApp: NSRunningApplication?
    private weak var previousKey: NSWindow?
    private var activity: NSObjectProtocol?
    private var shouldHideCursor = false
    private var cursorHidden = false
    private var context: LAContext?
    private var promptWindows = PrivacyPromptWindows()
    private var timeout: Task<Void, Never>?
    var onChange: ((Bool) -> Void)?
    var isActive: Bool { session != nil }

    func start(settings: AppSettings) throws {
        guard session == nil else { return }
        guard !NSScreen.screens.isEmpty else { throw StartError.unavailable }
        guard !IsSecureEventInputEnabled() else { throw StartError.secureInput }
        if settings.privacy.requiresAuthentication,
           !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) {
            throw StartError.authentication
        }
        let input = PrivacyInput(shortcut: settings.privacyScreenHotKeyConfiguration) { [weak self] in
            self?.requestExit()
        }
        guard input.start() else { throw StartError.input }
        self.input = input
        session = PrivacySession(requiresAuthentication: settings.privacy.requiresAuthentication)
        selection = settings.privacy.wallpaper
        shouldHideCursor = settings.privacy.hidesCursor
        previousApp = NSWorkspace.shared.frontmostApplication
        previousKey = NSApp.keyWindow
        onChange?(true)

        var options: ProcessInfo.ActivityOptions = []
        if settings.privacy.preventsSleep { options.insert(.idleSystemSleepDisabled) }
        if settings.privacy.keepsDisplayAwake { options.insert(.idleDisplaySleepDisabled) }
        if !options.isEmpty {
            activity = ProcessInfo.processInfo.beginActivity(options: options, reason: "隐私屏保")
        }

        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(refresh), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(cancelAuthentication), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(suspend), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(resume), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        setCursorHidden(shouldHideCursor)
    }

    @objc private func refresh() {
        guard isActive else { return }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        // Cover new outputs before retiring old surfaces. A transient empty
        // display list during a mode switch must never end this session.
        var next: [CGDirectDisplayID: PrivacyPanel] = [:]
        for screen in screens {
            let panel = panels.removeValue(forKey: screen.displayID) ?? PrivacyPanel(frame: screen.frame)
            panel.setFrame(screen.frame, display: true)
            if context == nil { panel.level = PrivacyPanel.shieldLevel }
            panel.refresh(selection, scale: screen.backingScaleFactor, cache: wallpapers)
            if context == nil || !panel.isVisible { panel.orderFrontRegardless() }
            next[screen.displayID] = panel
        }
        for old in panels.values { old.retire() }
        panels = next
        if context == nil, input?.suspended == false, !panels.values.contains(where: \.isKeyWindow) {
            let screen = DisplayCoordinates.screen(at: NSEvent.mouseLocation, in: screens, frame: \.frame) ?? screens[0]
            panels[screen.displayID]?.makeKey()
        }
    }

    private func requestExit() {
        guard input?.suspended == false else { return }
        switch session?.requestExit() {
        case .dismiss: stop()
        case .ignore, nil: break
        case .authenticate:
            guard let attempt = session?.attempt else { return }
            let context = LAContext()
            context.localizedCancelTitle = "保持遮挡"
            self.context = context
            setCursorHidden(false)
            input?.authenticating = true
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "退出隐私屏保") { [weak self] ok, _ in
                DispatchQueue.main.async { self?.finishAuthentication(attempt, success: ok) }
            }
            // A system prompt interrupted by a display change must not strand
            // the user in a pending state. The same chord can be retried.
            timeout = Task { [weak self] in
                let start = ContinuousClock.now
                let deadline = start + .seconds(45)
                while ContinuousClock.now < deadline {
                    let delay: Duration = ContinuousClock.now < start + .seconds(3) ? .milliseconds(150) : .milliseconds(500)
                    do { try await Task.sleep(for: delay) } catch { return }
                    guard let self, self.session?.attempt == attempt else { return }
                    if self.accommodatePrompt() { break }
                }
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                self?.finishAuthentication(attempt, success: false)
            }
        }
    }

    // LocalAuthentication owns its own window. If it appeared behind a
    // shield, move only that shield immediately below the trusted prompt.
    // Never lower a shield past an intervening window or the menu bar.
    private func accommodatePrompt() -> Bool {
        guard let rows = WindowList.read(), let primary = NSScreen.screens.first else { return false }
        let windows = WindowList.candidates(from: rows, primaryMaxY: primary.frame.maxY, ownPID: getpid())
        guard let prompt = windows.first(where: {
            $0.layer > NSWindow.Level.statusBar.rawValue && !$0.isOwnedBySelf &&
                PrivacyInputPolicy.isAuthenticationAgent(pid: $0.ownerPID)
        }) else { return false }
        var visible = false
        for panel in panels.values where panel.frame.intersects(prompt.bounds) {
            let stack = windows.filter { $0.bounds.intersects(panel.frame) }
            switch PrivacyPromptStep.next(in: stack, shield: panel.windowNumber, prompt: prompt.windowNumber) {
            case .wait: return false
            case .visible: visible = true
            case .lowerOwned(let numbers):
                for window in NSApp.windows where numbers.contains(window.windowNumber) {
                    promptWindows.lower(window, below: prompt.layer)
                }
                return false
            case .moveShield:
                panel.level = .init(rawValue: prompt.layer)
                panel.order(.below, relativeTo: prompt.windowNumber)
                // Verify the actual order with the next WindowServer snapshot.
                return false
            }
        }
        return visible
    }

    private func finishAuthentication(_ attempt: UUID, success: Bool) {
        guard attempt == session?.attempt else { return }
        input?.authenticating = false
        timeout?.cancel()
        context?.invalidate()
        context = nil
        restorePromptWindows()
        if session?.complete(attempt, success: success) == true {
            stop()
        } else if input?.suspended == false {
            refresh()
            setCursorHidden(shouldHideCursor)
        }
    }

    private func restorePromptWindows() {
        for panel in panels.values { panel.level = PrivacyPanel.shieldLevel }
        promptWindows.restore()
    }

    @objc private func cancelAuthentication() {
        if let attempt = session?.attempt { finishAuthentication(attempt, success: false) }
    }

    @objc private func suspend() {
        input?.suspended = true
        cancelAuthentication()
        setCursorHidden(false)
    }

    @objc private func resume() {
        guard isActive else { return }
        input?.suspended = false
        refresh()
        setCursorHidden(shouldHideCursor)
    }

    private func setCursorHidden(_ hidden: Bool) {
        guard cursorHidden != hidden else { return }
        if hidden { NSCursor.hide() } else { NSCursor.unhide() }
        cursorHidden = hidden
    }

    func stop() {
        guard isActive else { return }
        session = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        timeout?.cancel()
        context?.invalidate()
        context = nil
        restorePromptWindows()
        for panel in panels.values { panel.retire() }
        panels.removeAll()
        setCursorHidden(false)
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        input?.stop()
        input = nil
        onChange?(false)
        if let previousApp, !previousApp.isTerminated, previousApp != NSRunningApplication.current {
            previousApp.activate()
        } else if let previousKey, previousKey.isVisible {
            previousKey.makeKey()
        }
        previousKey = nil
        previousApp = nil
    }
}
