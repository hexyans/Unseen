import AppKit

extension AppDelegate {
    // MARK: - Application menu actions

    /// The standard panel renders `版本 1.1.7 (5)` when AppKit can read both
    /// version keys: the parenthesised part is `CFBundleVersion`, the build
    /// counter the release script bumps. That number only matters to the build
    /// and the signature, so it is suppressed here; `Info.plist` still carries it.
    @objc func showAbout() {
        let shortVersion = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? ""
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Unseen",
            .applicationVersion: shortVersion,
            .version: ""
        ])
    }

    @objc func showHelp() {
        NSWorkspace.shared.open(
            URL(fileURLWithPath: Bundle.main.bundlePath)
                .deletingLastPathComponent()
                .appendingPathComponent("README.md")
        )
    }

    @objc func showHistoryPage() { commands.send(.show(.history)) }
    @objc func showPinboardPage() { commands.send(.show(.pins)) }
    @objc func showCapturePage() { commands.send(.show(.capture)) }
    @objc func showSettingsPage() { commands.send(.show(.settings)) }
    @objc func openSettingsFromMenu() { commands.send(.show(.settings)) }
    @objc func openPanelFromMenu() { commands.send(.showPanel) }
    @objc func captureRegionFromMenu() { commands.send(.capture(.selection(.region))) }
    @objc func instantWindowFromMenu() { commands.send(.capture(.instant(.window))) }
    @objc func captureWindowFromMenu() { commands.send(.capture(.selection(.window))) }
    @objc func instantFullScreenFromMenu() { commands.send(.capture(.instant(.fullScreen))) }
    @objc func captureOCRFromMenu() { commands.send(.capture(.ocr)) }
    @objc func captureScrollFromMenu() { commands.send(.capture(.scroll)) }
    @objc func captureDelayFromMenu() { commands.send(.capture(.delay)) }
    @objc func captureMultiWindowFromMenu() { commands.send(.capture(.multiWindow)) }
    @objc func capturePresetFromMenu() { commands.send(.capture(.preset)) }
    @objc func toggleRecordingFromMenu() { commands.send(.capture(.record)) }
    @objc func colorPickerFromMenu() { commands.send(.capture(.colorPicker)) }
    @objc func beautifyFromMenu() { commands.send(.capture(.beautify)) }
    @objc func toggleCameraFromMenu() { commands.send(.toggleCamera) }
    @objc func toggleKeyDisplayFromMenu() { commands.send(.toggleKeyDisplay) }
    @objc func startPrivacyScreen() { commands.send(.privacyScreen) }
    @objc func recoverRecordingFromMenu() { commands.send(.recoverRecording) }

    @objc func resizeWindowFromMenu(_ sender: NSMenuItem?) {
        commands.send(.resize(Self.windowTargetPID(sender)))
    }

    @objc func placeWindowFromMenu(_ sender: NSMenuItem?) {
        commands.send(.place(Self.windowTargetPID(sender), .menu))
    }

    private static func windowTargetPID(_ sender: NSMenuItem?) -> pid_t? {
        guard let app = (sender?.representedObject as? NSRunningApplication) ?? NSWorkspace.shared.frontmostApplication,
              !app.isTerminated else { return nil }
        return app.processIdentifier
    }

    func menuWillOpen(_ menu: NSMenu) {
        recoveryMenu.refresh()
        guard menu === statusItem?.menu else { return }
        // Resolve the status menu's caller before AppKit dispatches its action.
        let caller = NSWorkspace.shared.frontmostApplication
        for item in menu.items where item.action == #selector(resizeWindowFromMenu(_:)) ||
                                     item.action == #selector(placeWindowFromMenu(_:)) {
            item.representedObject = caller
        }
    }

    // MARK: - Global hotkeys

    func applyHotKeys() {
        let model = app.model
        let settings = model.settings

        let center = GlobalHotKeyCenter.shared
        // Release the old profile first so a key can move between actions.
        // Temporary scroll commands are not part of this profile.
        for fields in AppSettings.globalShortcuts { center.unregister(fields.action) }

        var errors: [HotKeyConfiguration: String] = [:]
        for fields in AppSettings.globalShortcuts {
            let state = settings.hotKeyState(fields.id)
            guard let binding = commands.binding(
                for: fields.action,
                controlOnly: state.configuration.isControlOnly,
                target: { Self.windowTargetPID(nil) }
            ) else { continue }
            if !center.set(
                fields.action,
                configuration: AppSettings.registeredConfiguration(enabled: state.enabled, state.configuration),
                onRelease: binding.release,
                onCancel: binding.cancel,
                handler: binding.press
            ) {
                errors[state.configuration] = center.lastErrors[fields.action]
            }
        }

        model.hotKeyRegistrationErrors = errors

        // The status menu prints each row's shortcut, so a re-bind or a
        // switched-off feature has to rebuild it — the menu is a snapshot.
        refreshStatusMenu()
        updateToolTip()
    }
}
