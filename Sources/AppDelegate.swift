import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private(set) var app: AppContainer!
    var commands: AppCommandRouter!
    let recoveryMenu = RecordingRecoveryMenu()
    private let recoveryCleanup = RecordingRecoveryCleanup()
    var statusItem: NSStatusItem!
    private(set) var statusIcon: NSImage?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !runStandaloneProbe() else { return }
        configureAppIcon()
        app = AppContainer()
        let model = app.model
        let router = app.makeRouter()
        commands = router
        router.connect(to: model)
        model.onHotKeyChanged = { [weak self] in self?.applyHotKeys() }
        model.onRequestApplyActivationPolicy = { [weak self] in self?.applyActivationPolicy() }
        app.onMenuChanged = { [weak self] in self?.refreshStatusMenu() }
        app.onRecoveryChanged = { [weak self] in self?.refreshRecovery() }
        app.capture.onRecordingChanged = { [weak self] state, elapsedText in
            if state == .idle || state == .finished { self?.refreshRecovery() }
            self?.updateRecordingStatus(state: state, elapsedText: elapsedText)
        }

        setUpStatusItem()
        applyHotKeys()
        AppMenuBuilder.install(appName: "Unseen", delegate: self)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(recordingStorageAvailable),
                              name: NSWorkspace.didMountNotification, object: nil)
        workspace.addObserver(self, selector: #selector(refreshRecovery),
                              name: NSWorkspace.didWakeNotification, object: nil)
        recordingStorageAvailable()
        applyActivationPolicy()
        model.permissions.refreshAccessibilityStatus()
        DebugLog.log("accessibility trusted at launch: \(model.permissions.accessibilityTrusted)")

        // The user leaves for System Settings to grant Accessibility access and
        // comes back through this notification; nothing else would refresh it.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationBecameActive),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )

        guard !runLaunchProbe() else { return }
        commands.send(.show(.settings))
        // With 通用 → 在 Dock 中显示 switched off the process starts as an
        // accessory app, and AppKit does not give a freshly launched accessory
        // app the foreground: the window would be built but stay behind
        // whatever was frontmost. `show` already calls `NSApp.activate()`,
        // which is not enough here, so ask for the activation explicitly —
        // 「启动即见设置页」 must hold for both activation policies.
        NSApp.activate(ignoringOtherApps: true)
        NSRunningApplication.current.activate(options: [.activateAllWindows])

        // The interactive probe posts synthetic keystrokes and opens windows;
        // trace-only runs (UNSEEN_TRACE) must not arm it.
        if ProcessInfo.processInfo.environment["UNSEEN_DEBUG"] != nil {
            scheduleDebugProbe()
        }
    }

    @objc private func recordingStorageAvailable() {
        RecordingRecovery.retryDiscarded()
        refreshRecovery()
    }

    @objc private func refreshRecovery() {
        recoveryMenu.refresh()
        recoveryCleanup.refresh()
    }

    @objc private func applicationBecameActive() {
        app.model.permissions.refreshAccessibilityStatus()
        if app.model.settings.windowPlacementHotKeyConfiguration.isControlOnly, app.model.permissions.accessibilityTrusted,
           GlobalHotKeyCenter.shared.lastErrors[.windowPlacement] != nil {
            applyHotKeys()
        }
    }

    // MARK: - Dock / activation policy

    /// A clipboard manager lives in the menu bar, but the user asked for a real
    /// app window too — so the Dock icon is on by default and can be turned off.
    private func applyActivationPolicy() {
        NSApp.setActivationPolicy(app.model.settings.showInDock ? .regular : .accessory)
        statusItem?.isVisible = app.model.settings.menuBarIconVisible
        app.model.settings.applyAppearance()
    }

    /// Clicking the Dock icon (or re-launching) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !app.privacyScreen.isActive else { return false }
        app.mainWindow.showFrontmost()
        return true
    }

    /// Quitting from the Dock happens with windows open; do not treat the last
    /// window closing as a reason to quit.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        guard let app else { return }
        app.privacyScreen.stop()
        app.model.stopMonitoring()
        app.model.pinboard.flushPendingChanges()
        DebugLog.log("terminating with \(app.model.pinboard.count) pin(s)")
    }

    private func configureAppIcon() {
        // Read the original artwork before macOS adds a background to the app icon.
        var url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        #if DEBUG
        // swift run has no .app bundle.
        if url == nil {
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            url = root.appendingPathComponent("Resources/AppIcon.icns")
        }
        #endif
        let artwork = url.flatMap { NSImage(contentsOf: $0) }
        // Let macOS select the packaged icon's appearance, even while running.
        if let artwork, Bundle.main.object(forInfoDictionaryKey: "CFBundleIconName") == nil {
            NSApp.applicationIconImage = artwork
        }

        // The menu bar always uses the transparent cat, without the Dock background.
        statusIcon = (artwork ?? NSApp.applicationIconImage)?.copy() as? NSImage
        statusIcon?.size = NSSize(width: 20, height: 20)
        statusIcon?.isTemplate = false
        statusIcon?.accessibilityDescription = "Unseen"
    }
}
