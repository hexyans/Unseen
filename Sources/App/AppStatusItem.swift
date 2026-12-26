import AppKit

extension AppDelegate {
    // MARK: - Status item

    func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        // AppKit owns the left click once `menu` is set. Deliberately no
        // target/action here: the old action toggled the clipboard panel, and
        // setting both would show the menu *and* pop the panel.
        button.imagePosition = .imageOnly
        refreshStatusMenu()
        refreshStatusItem()
        updateToolTip()

        // 通用 → 菜单栏 edits which rows appear and in what order; rebuild the
        // menu as soon as a switch or a drag changes the configuration.
        NotificationCenter.default.addObserver(
            forName: .menuBarSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStatusMenu() }
        }
        NotificationCenter.default.addObserver(
            forName: .appearanceThemeDidChange,
            object: app.model.settings,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                AppearanceRuntime.applyTheme(self.app.model.settings.appearanceTheme)
                self.statusItem?.menu?.appearance = AppearanceRuntime.overrideAppearance
            }
        }
    }

    /// Rebuilds the status item's menu from the current 菜单栏 preferences.
    func refreshStatusMenu() {
        guard let statusItem, app != nil else { return }
        let menu = AppMenuBuilder.statusMenu(settings: app.model.settings, target: self)
        menu.delegate = self
        statusItem.menu = menu
    }

    private func refreshStatusItem() {
        guard let button = statusItem?.button else { return }
        button.imagePosition = .imageOnly
        button.image = statusIcon
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
    }

    /// While a recording runs the status item becomes "● MM:SS" (red) or
    /// "⏸ MM:SS" (orange, paused) and widens to fit; on stop it returns to the
    /// app icon.
    func updateRecordingStatus(state: RecordingState, elapsedText: String) {
        guard let statusItem, let button = statusItem.button else { return }
        switch state {
        case .recording, .paused:
            statusItem.length = NSStatusItem.variableLength
            button.image = nil
            button.imagePosition = .noImage
            let badge = RecordingStatusBadge.text(state: state, elapsedText: elapsedText)
                ?? "\(elapsedText)"
            button.attributedTitle = NSAttributedString(
                string: badge,
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: RecordingStatusBadge.isPaused(state)
                        ? NSColor.systemOrange
                        : NSColor.systemRed
                ]
            )
            DebugLog.log("status item: recording \(state.rawValue) \(elapsedText)")
        case .finished, .idle:
            statusItem.length = NSStatusItem.squareLength
            refreshStatusItem()
        }
    }

    func updateToolTip() {
        let settings = app.model.settings

        // A cleared slot is unbound; printing "A" for the zero key code would
        // claim a shortcut that the app does not own.
        func label(_ id: HotKeyBindingID) -> String {
            let state = settings.hotKeyState(id)
            return AppSettings.registeredConfiguration(enabled: state.enabled, state.configuration)?.displayString ?? "未绑定"
        }

        let parts = [
            "历史 \(label(.openPanel))", "钉图 \(label(.pin))", "截图 \(label(.region))",
            "窗口 \(label(.window))", "全屏 \(label(.fullScreen))", "OCR \(label(.ocr))",
            "滚动 \(label(.scroll))", "录屏 \(label(.record))", "取色 \(label(.colorPicker))"
        ]
        statusItem?.button?.toolTip = "Unseen（\(parts.joined(separator: " · "))）"
    }
}
