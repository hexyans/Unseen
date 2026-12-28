import AppKit
import SwiftUI

extension SettingsView {
    // MARK: - OCR

    var ocrTab: some View {
        page {
            if isSelected(PageGroupID.ocrLanguage) { ocrLanguageGroup }
            if isSelected(PageGroupID.ocrBehavior) { ocrBehaviorGroup }
        }
    }

    private var ocrLanguageGroup: some View {
        group(
            "语言",
            footer: "缺少语言包时改用英语识别。"
        ) {
            GroupRow(
                symbol: "character.book.closed",
                color: .teal,
                title: "识别语言"
            ) {
                NeutralSegmentedControl(
                    items: Self.ocrLanguageOptions.map(\.value),
                    selection: binding(\.tools.ocrLanguage),
                    title: { value in
                        Self.ocrLanguageOptions.first { $0.value == value }?.title ?? value
                    }
                )
                .fixedSize()
            }

            GroupDivider()

            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "启用识别文字快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.ocrHotKeyEnabled },
                    set: {
                        settings.shortcuts.ocrHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "识别文字快捷键"
            ) {
                shortcutRecorder(.ocr)
            }
        }
    }

    private var ocrBehaviorGroup: some View {
        group(
            "识别与结果",
            footer: "结果窗口中按 ⌘C 复制选中文字，Esc 关闭。"
        ) {
            GroupRow(
                symbol: "barcode.viewfinder",
                color: .blue,
                title: "同时识别条码 / 二维码"
            ) {
                toggle(binding(\.tools.ocrDetectBarcodes))
            }

            GroupDivider()

            GroupRow(
                symbol: "doc.on.clipboard",
                color: .green,
                title: "识别后直接复制并关闭"
            ) {
                toggle(binding(\.tools.ocrAutoCopy))
            }
        }
    }

    // MARK: - 取色器

    var colorPickerTab: some View {
        page {
            if isSelected(PageGroupID.colorPickerFormat) { colorPickerFormatGroup }
            if isSelected(PageGroupID.colorPickerRecent) { colorPickerRecentGroup }
        }
    }

    private var colorPickerFormatGroup: some View {
        group(
            "复制格式",
            footer: "取色时按 Tab 切换 HEX 和 RGB，Esc 取消。"
        ) {
            GroupRow(
                symbol: "eyedropper.halffull",
                color: .pink,
                title: "默认格式",
                subtitle: settings.tools.colorPickFormat == .hsl
                    ? "HSL，例如 hsl(30, 100%, 50%)"
                    : (settings.tools.colorPickFormat == .hex ? "HEX（#RRGGBB）" : "RGB（rgb(r, g, b)）")
            ) {
                NeutralSegmentedControl(
                    items: ColorPickFormat.allCases,
                    selection: Binding(
                        get: { settings.tools.colorPickFormat },
                        set: { settings.tools.colorPickerFormat = $0.rawValue }
                    ),
                    title: { $0.title }
                )
                .fixedSize()
            }

            GroupDivider()

            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "启用取色器快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.colorPickerHotKeyEnabled },
                    set: {
                        settings.shortcuts.colorPickerHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "取色器快捷键"
            ) {
                shortcutRecorder(.colorPicker)
            }
        }
    }

    private var colorPickerRecentGroup: some View {
        group(
            "最近颜色",
            footer: settings.tools.recentPickedColors.isEmpty
                ? nil : "点击色块复制 HEX，最多保留 \(AppSettings.recentPickedColorsLimit) 个。"
        ) {
            if settings.tools.recentPickedColors.isEmpty {
                GroupRow(
                    symbol: "swatchpalette",
                    color: .gray,
                    title: "暂无颜色"
                )
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(settings.tools.recentPickedColors, id: \.self) { hex in
                        Button {
                            Self.copyRecentColor(hex, flash: flash)
                        } label: {
                            VStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(AnnotationDefaults.parseHex(hex).map { Color(nsColor: $0) } ?? .gray)
                                    .frame(width: 30, height: 30)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                                    )
                                Text("#\(hex)")
                                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("复制 #\(hex)")
                    }
                }
                .padding(14)

                GroupDivider()

                GroupRow(
                    symbol: "trash",
                    color: .orange,
                    title: "清空最近颜色"
                ) {
                    NeutralCapsuleButton(
                        title: "清空",
                        ink: .red,
                        help: "清空最近拾取的颜色"
                    ) {
                        settings.tools.recentPickedColors = []
                    }
                }
            }
        }
    }

    static func copyRecentColor(
        _ hex: String, to pasteboard: any CapturePasteboard = NSPasteboard.general, flash: (String) -> Void
    ) {
        let text = "#\(hex)"
        flash(pasteboard.writeText(text) ? "已复制 \(text)" : "复制 \(text) 失败，请再次点击色块重试")
    }

    // MARK: - 调整窗口

    var windowResizeTab: some View {
        page {
            if isSelected(PageGroupID.windowResizeShortcut) {
                group(
                    "快捷键与权限",
                    footer: "输入 400\u{00A0}×\u{00A0}300 后按回车。按住快捷放置键选方向，松开确认。在圆心停留 0.6\u{00A0}秒可最大化。"
                ) {
                    hotKeyRow(.windowResize)
                    GroupDivider()
                    hotKeyRow(.windowPlacement)
                    GroupDivider()
                    GroupRow(
                        symbol: "hand.raised", color: .indigo, title: "辅助功能权限",
                        subtitle: "用于调整其他应用的窗口",
                        value: keyDisplayTrusted ? "已允许" : "未允许"
                    ) {
                        if !keyDisplayTrusted {
                            NeutralCapsuleButton(title: "去授权", symbol: "arrow.up.forward.app") {
                                KeyEventMonitor.requestAccessibilityPermission()
                                KeyEventMonitor.openAccessibilitySettings()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 按键显示

    var keyDisplayTab: some View {
        page {
            if isSelected(PageGroupID.keyDisplayToggle) { keyDisplayToggleGroup }
            if isSelected(PageGroupID.keyDisplayPlacement) { keyDisplayPlacementGroup }
        }
    }

    private var keyDisplayToggleGroup: some View {
        group(
            "开关与权限",
            footer: "仅在获得辅助功能权限后读取按键，不拦截或修改输入。"
        ) {
            GroupRow(
                symbol: "keyboard.fill",
                color: .blue,
                title: "显示按下的按键"
            ) {
                toggle(binding(\.tools.keyDisplayEnabled))
            }

            GroupDivider()

            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "启用按键显示快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.keyDisplayHotKeyEnabled },
                    set: {
                        settings.shortcuts.keyDisplayHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "keyboard",
                color: .indigo,
                title: "按键显示"
            ) {
                shortcutRecorder(.keyDisplay)
            }

            GroupDivider()

            GroupRow(
                symbol: keyDisplayTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                color: keyDisplayTrusted ? .green : .orange,
                title: "辅助功能权限",
                value: keyDisplayTrusted ? "已允许" : "未允许"
            ) {
                HStack(spacing: 6) {
                    NeutralCapsuleButton(
                        title: "去授权",
                        symbol: "arrow.up.forward.app",
                        help: "打开系统设置，把 Unseen 加进辅助功能列表"
                    ) {
                        KeyEventMonitor.requestAccessibilityPermission()
                        KeyEventMonitor.openAccessibilitySettings()
                        refreshPermissions()
                    }
                    NeutralCapsuleButton(
                        title: "检查",
                        help: "重新读取辅助功能授权状态"
                    ) {
                        refreshPermissions()
                    }
                }
            }
        }
    }

    private var keyDisplayPlacementGroup: some View {
        group("显示位置") {
            GroupRow(symbol: "rectangle.bottomthird.inset.filled", color: .indigo, title: "显示位置") {
                NeutralCapsuleMenu(
                    items: KeyDisplayPosition.allCases.map(\.rawValue),
                    selection: binding(\.tools.keyDisplayPosition),
                    title: { KeyDisplayPosition(rawValue: $0)?.title ?? $0 },
                    width: 110,
                    help: "选择按键提示出现在屏幕的哪一处"
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "timer",
                color: .orange,
                title: "停留时长"
            ) {
                NeutralCapsuleMenu(
                    items: [1.0, 2.0, 3.0, 5.0],
                    selection: binding(\.tools.keyDisplayDuration),
                    title: { String(format: "%.0f 秒", $0) },
                    width: 92,
                    help: "选择按键提示停留多久后淡出"
                )
            }
        }
    }

    // MARK: - 摄像头

    var cameraTab: some View {
        page {
            if isSelected(PageGroupID.cameraToggle) { cameraToggleGroup }
            if isSelected(PageGroupID.cameraPlacement) { cameraPlacementGroup }
        }
    }

    private var cameraToggleGroup: some View {
        group(
            "开关与权限",
            footer: "录屏区域内的摄像头画面会被录入，截图和长截图会隐藏它。"
        ) {
            GroupRow(
                symbol: "video.fill",
                color: .teal,
                title: "录屏时显示摄像头"
            ) {
                toggle(Binding(
                    get: { settings.tools.cameraOverlayEnabled },
                    set: { enabled in
                        settings.tools.cameraOverlayEnabled = enabled
                        model.onCameraSettingsChanged?()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: cameraPermission.isAuthorized ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                color: cameraPermission.isAuthorized ? .green : .orange,
                title: "摄像头权限",
                subtitle: cameraPermission.subtitle,
                value: cameraPermission.title
            ) {
                HStack(spacing: 6) {
                    if cameraPermission == .notDetermined {
                        NeutralCapsuleButton(
                            title: "请求权限",
                            symbol: "video",
                            emphasis: .primary,
                            help: "向系统请求摄像头授权"
                        ) {
                            Task { @MainActor in
                                _ = await CameraPermission.requestAccess()
                                cameraPermission = CameraPermission.current
                                flash(cameraPermission.isAuthorized ? "已获得摄像头权限" : "未获得摄像头权限")
                            }
                        }
                    } else {
                        NeutralCapsuleButton(
                            title: "去授权",
                            symbol: "arrow.up.forward.app",
                            emphasis: .primary,
                            help: "打开系统设置的摄像头面板"
                        ) {
                            CameraPermission.openSettings()
                        }
                    }
                    NeutralCapsuleButton(
                        title: "检查",
                        help: "重新读取摄像头授权状态"
                    ) {
                        cameraPermission = CameraPermission.current
                    }
                }
            }
        }
    }

    private var cameraPlacementGroup: some View {
        group("位置与尺寸") {
            GroupRow(
                symbol: "rectangle.inset.filled",
                color: .indigo,
                title: "位置"
            ) {
                NeutralCapsuleMenu(
                    items: CameraPosition.allCases.map(\.rawValue),
                    selection: Binding(
                        get: { settings.tools.cameraOverlayPosition },
                        set: { raw in
                            settings.tools.cameraOverlayPosition = raw
                            model.onCameraSettingsChanged?()
                        }
                    ),
                    title: { CameraPosition(rawValue: $0)?.title ?? $0 },
                    width: 100,
                    help: "选择摄像头画中画所在的角落"
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "arrow.up.left.and.arrow.down.right",
                color: .purple,
                title: "尺寸",
                subtitle: "\(Int(settings.tools.cameraOverlaySizeValue.size.width))\u{00A0}×\u{00A0}"
                    + "\(Int(settings.tools.cameraOverlaySizeValue.size.height))\u{00A0}pt"
            ) {
                NeutralSegmentedControl(
                    items: CameraSize.allCases.map(\.rawValue),
                    selection: Binding(
                        get: { settings.tools.cameraOverlaySize },
                        set: { raw in
                            settings.tools.cameraOverlaySize = raw
                            model.onCameraSettingsChanged?()
                        }
                    ),
                    title: { CameraSize(rawValue: $0)?.title ?? $0 }
                )
                .fixedSize()
            }
        }
    }
}
