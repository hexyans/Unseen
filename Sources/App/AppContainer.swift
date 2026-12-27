import AppKit

/// Created only for a normal launch, after standalone tests and probes have returned.
@MainActor
final class AppContainer {
    let model: AppModel
    let navigation: NavigationState
    let quickLook: QuickLookController
    let panelController: PanelController
    let mainWindow: MainWindowController
    let capture: CaptureCoordinator
    let privacyScreen = PrivacyScreenController()
    private lazy var windowResizePanel = WindowResizePanel()
    private lazy var windowPlacement = WindowPlacementController(report: AppContainer.reportPlacementError)
    private var isRecoveringRecording = false
    var onRecoveryChanged: (() -> Void)?
    var onMenuChanged: (() -> Void)?

    init() {
        let model = AppModel()
        model.startMonitoring()
        self.model = model
        model.settings.applyAppearance()

        navigation = NavigationState()
        // 设置 → 截图 → 默认模式 seeds the capture tool's selected mode; the
        // state already starts from `NavigationDefaults.captureTool`.
        quickLook = QuickLookController(model: model)
        panelController = PanelController(model: model, quickLook: quickLook)
        mainWindow = MainWindowController(model: model, navigation: navigation)
        capture = CaptureCoordinator(settings: model.settings) { [pinboard = model.pinboard] image, frame in
            pinboard.pinImage(image, preferredFrame: frame)
        }

        privacyScreen.wallpapers.start(settings: model.settings)
        privacyScreen.onChange = { [weak self] covered in
            guard let self else { return }
            if covered {
                windowPlacement.cancel()
                panelController.hide()
            }
            GlobalHotKeyCenter.shared.setPrivacyScreenActive(covered)
            capture.setPrivacyScreenActive(covered)
        }
        model.onCameraSettingsChanged = { [weak self] in self?.capture.applyCameraSettings() }
        model.album.onRequestShowMessage = { message in
            let alert = NSAlert()
            alert.messageText = "无法存入「照片」"
            alert.informativeText = message
            alert.alertStyle = .warning
            alert.addButton(withTitle: "好")
            if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }
    }

    func makeRouter() -> AppCommandRouter {
        AppCommandRouter(
            hidePanel: { [weak self] in
                guard let self, panelController.isVisible else { return }
                panelController.hide()
            },
            perform: { [weak self] in self?.perform($0) }
        )
    }

    private func perform(_ command: AppCommand) {
        switch command {
        case .capture(let operation): performCapture(operation)
        case .show(let section): mainWindow.show(section: section)
        case .showAlbumSettings:
            navigation.item = .album
            navigation.groupID = AlbumPageGroup.folder
            mainWindow.show(section: .album)
        case .showPanel:
            guard !privacyScreen.isActive else { return }
            panelController.show()
        case .togglePanel: panelController.toggle()
        case .hidePanel: panelController.hide()
        case .pin:
            // Carbon sees ⌘⇧P before the panel's local key monitor.
            if panelController.isKeyWindow { panelController.pinHoveredOrSelected() }
            else { pinLastImage() }
        case .pinClipboard:
            guard let image = NSImage(pasteboard: .general), model.pinboard.pinImage(image) else {
                NSSound.beep()
                return
            }
        case .togglePins: model.pinboard.toggleAllVisibility()
        case .resize(let pid): windowResizePanel.show(for: pid)
        case .place(let pid, let mode): windowPlacement.begin(for: pid, mode: mode)
        case .releasePlacement: windowPlacement.releaseHotKey()
        case .cancelPlacement: windowPlacement.cancelHotKey()
        case .privacyScreen: startPrivacyScreen()
        case .toggleKeyDisplay:
            model.settings.tools.keyDisplayEnabled.toggle()
            onMenuChanged?()
        case .toggleCamera: capture.toggleCameraOverlay()
        case .recoverRecording: recoverRecording()
        case .quit: NSApp.terminate(nil)
        }
    }

    private func performCapture(_ operation: CaptureCommand) {
        switch operation {
        case .selection(let mode): capture.start(mode)
        case .instant(let kind): _ = capture.startInstant(kind)
        case .ocr: capture.startOCR()
        case .scroll: capture.startScroll()
        case .record: capture.toggleRecording()
        case .colorPicker: capture.startColorPicker()
        case .beautify: capture.startBeautify()
        case .preset: capture.startPreset()
        case .delay: capture.startDelay()
        case .multiWindow: capture.startMultiWindow()
        }
    }

    /// Global shortcut: pin the newest image without opening the panel first.
    /// Reuses the exact ⌘P path — `PanelController.pinSelected` also ends in
    /// `AppModel.pinToScreen` — so both entry points share one implementation.
    private func pinLastImage() {
        let newest: ClipItem?
        do { newest = try model.history.newestImage() }
        catch {
            model.presentError(error.localizedDescription)
            return
        }

        guard let newest else {
            DebugLog.log("pinLastImage: no image in history")
            if panelController.isVisible {
                // There is a surface for the alert, so say why nothing happened.
                model.presentError("历史里还没有图片，先复制一张图片再试。")
            } else {
                // No panel to host an alert; a beep confirms the key did fire
                // instead of stashing an error that pops up much later.
                NSSound.beep()
            }
            return
        }

        DebugLog.log("pinLastImage: pinning item \(newest.id)")
        let pinned = model.pinToScreen(newest)
        DebugLog.log("pinLastImage: result=\(pinned) pins=\(model.pinboard.count)")
    }

    private static func reportPlacementError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "无法放置窗口"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "好")
        if (error as? WindowResizeError) == .permissionRequired {
            alert.addButton(withTitle: "打开辅助功能设置")
        }
        if alert.runModal() == .alertSecondButtonReturn {
            _ = KeyEventMonitor.requestAccessibilityPermission()
            KeyEventMonitor.openAccessibilitySettings()
        }
    }

    private func recoverRecording() {
        guard !isRecoveringRecording else { return }
        isRecoveringRecording = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isRecoveringRecording = false
                self.onRecoveryChanged?()
            }
            let candidates = await RecordingRecovery.pending()
            let alert = NSAlert()
            alert.messageText = "恢复上次录屏"
            if candidates.isEmpty {
                alert.informativeText = "没有找到可以播放的未完成录像。"
                alert.addButton(withTitle: "好")
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
                return
            }

            alert.informativeText = "选择要恢复的录像。录屏失败满 1 小时后，未恢复的片段会自动删除。"
            let picker = NSPopUpButton(frame: CGRect(x: 0, y: 0, width: 320, height: 28), pullsDown: false)
            for candidate in candidates {
                let name = RecordingNaming.fileName(date: candidate.file.date, format: candidate.file.format)
                picker.addItem(withTitle: "\(name) · \(ScreenRecorder.elapsedText(candidate.duration))")
            }
            picker.setAccessibilityLabel("可恢复的录屏")
            alert.accessoryView = picker
            alert.addButton(withTitle: "恢复")
            alert.addButton(withTitle: "稍后")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn,
                  candidates.indices.contains(picker.indexOfSelectedItem) else { return }

            let resultAlert = NSAlert()
            do {
                let result = try await RecordingRecovery.recover(candidates[picker.indexOfSelectedItem])
                resultAlert.messageText = "录屏已恢复"
                resultAlert.informativeText = (["已保存到 \(result.url.path)"] + result.warnings).joined(separator: "\n\n")
            } catch {
                resultAlert.alertStyle = .warning
                resultAlert.messageText = "暂时无法恢复录屏"
                resultAlert.informativeText = error.localizedDescription
            }
            resultAlert.addButton(withTitle: "好")
            NSApp.activate(ignoringOtherApps: true)
            resultAlert.runModal()
        }
    }

    private func startPrivacyScreen() {
        guard !privacyScreen.isActive else { return }
        let shortcut = model.settings.privacyScreenHotKeyConfiguration
        if !KeyCodeFormatter.isUsableGlobalHotKey(shortcut.modifiers) || model.hotKeyRegistrationErrors[shortcut] != nil {
            let alert = NSAlert()
            alert.messageText = "请记住备用退出快捷键"
            alert.informativeText = "常用快捷键未绑定或被占用。开启后，按 \(PrivacyInputPolicy.backupShortcut.displayString) 退出隐私屏保。"
            alert.addButton(withTitle: "开启")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        do {
            try privacyScreen.start(settings: model.settings)
        } catch {
            let alert = NSAlert()
            alert.messageText = "未开启隐私屏保"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "好")
            if error as? PrivacyScreenController.StartError == .input {
                alert.addButton(withTitle: "打开辅助功能设置")
            }
            if alert.runModal() == .alertSecondButtonReturn {
                _ = KeyEventMonitor.requestAccessibilityPermission()
                KeyEventMonitor.openAccessibilitySettings()
            }
        }
    }

}
