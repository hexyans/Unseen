import AppKit
import SwiftUI

extension SettingsView {
    // MARK: - OCR

    var ocrTab: some View {
        page("Vision 的识别语言、条码检测，以及结果窗口的行为。") {
            if isSelected(PageGroupID.ocrLanguage) { ocrLanguageGroup }
            if isSelected(PageGroupID.ocrBehavior) { ocrBehaviorGroup }
        }
    }

    private var ocrLanguageGroup: some View {
        group(
            "语言",
            footer: "语言包缺失时会自动退回 English，不会丢掉整次识别。"
        ) {
            GroupRow(
                symbol: "character.book.closed",
                color: .teal,
                title: "识别语言",
                subtitle: "混合排版建议中英"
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
                title: "启用识别文字快捷键",
                subtitle: "关掉后只从菜单「截图 → 识别文字」触发"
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
                title: "识别文字快捷键",
                subtitle: "框选后直接识别"
            ) {
                shortcutRecorder(.ocr)
            }
        }
    }

    private var ocrBehaviorGroup: some View {
        group(
            "识别与结果",
            footer: "结果窗口的文字可选、可复制，高度上限 500 pt；条码/二维码结果排在最前。"
        ) {
            GroupRow(
                symbol: "barcode.viewfinder",
                color: .blue,
                title: "同时识别条码 / 二维码",
                subtitle: "QR、Code128、EAN 等常见码制"
            ) {
                toggle(binding(\.tools.ocrDetectBarcodes))
            }

            GroupDivider()

            GroupRow(
                symbol: "doc.on.clipboard",
                color: .green,
                title: "识别后直接复制并关闭",
                subtitle: "跳过结果窗口；适合只想要文字的场景"
            ) {
                toggle(binding(\.tools.ocrAutoCopy))
            }

            GroupDivider()

            GroupRow(
                symbol: "macwindow",
                color: .indigo,
                title: "结果窗口",
                subtitle: "非激活浮层，Esc 关闭，⌘C 复制当前选中的文字"
            )
        }
    }

    // MARK: - 取色器

    var colorPickerTab: some View {
        page("放大镜的复制格式、快捷键，以及最近拾取的颜色。") {
            if isSelected(PageGroupID.colorPickerFormat) { colorPickerFormatGroup }
            if isSelected(PageGroupID.colorPickerRecent) { colorPickerRecentGroup }
        }
    }

    private var colorPickerFormatGroup: some View {
        group(
            "复制格式",
            footer: "打开放大镜后 Tab 在 HEX / RGB 之间切换；点击复制，Esc 取消。"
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
                title: "启用取色器快捷键",
                subtitle: "关掉后只从菜单打开放大镜"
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
                title: "取色器快捷键",
                subtitle: "可在快捷键行直接修改"
            ) {
                shortcutRecorder(.colorPicker)
            }

            GroupDivider()

            GroupRow(
                symbol: "camera.metering.center.weighted",
                color: .teal,
                title: "取色数据源",
                subtitle: "启动时抓一张整屏快照，之后只读快照，不会把放大镜截进去"
            )
        }
    }

    private var colorPickerRecentGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupHeader("最近颜色")
            GroupSlab(footer: "点击色块复制 HEX；最多保留 \(AppSettings.recentPickedColorsLimit) 个。") {
                if settings.tools.recentPickedColors.isEmpty {
                    GroupRow(
                        symbol: "swatchpalette",
                        color: .gray,
                        title: "还没有取过色",
                        subtitle: "用取色快捷键打开放大镜，点一下屏幕"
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
    }

    static func copyRecentColor(
        _ hex: String, to pasteboard: any CapturePasteboard = NSPasteboard.general, flash: (String) -> Void
    ) {
        let text = "#\(hex)"
        flash(pasteboard.writeText(text) ? "已复制 \(text)" : "复制 \(text) 失败，请再次点击色块重试")
    }

    // MARK: - 按键显示

    var windowResizeTab: some View {
        page("选中一个窗口，输入精确尺寸，或将它快速放到屏幕指定位置。") {
            if isSelected(PageGroupID.windowResizeShortcut) {
                group("快捷键与权限", footer: "输入 400*300 后按回车应用。只输入长度时，回车会选中当前宽度。尺寸以点为单位，包含标题栏。按住放置快捷键，用指针选方向，松开确认。移到圆心可居中，停留 0.6 秒切换为最大化。从菜单启动时，可按 Tab 切换分屏比例，单击或回车确认，Esc 取消。") {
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

    var keyDisplayTab: some View {
        page("录制或截图时在屏幕上显示最近按下的组合键。") {
            if isSelected(PageGroupID.keyDisplayToggle) { keyDisplayToggleGroup }
            if isSelected(PageGroupID.keyDisplayPlacement) { keyDisplayPlacementGroup }
        }
    }

    private var keyDisplayToggleGroup: some View {
        group(
            "开关与权限",
            footer: "通过 CGEventTap 只读监听按键，不拦截也不改写输入。没有辅助功能权限时不会安装监听，也不会反复弹窗。"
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
                title: "启用按键显示快捷键",
                subtitle: "用一个全局键快速切换按键提示"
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
                subtitle: keyDisplayTrusted ? "已授权，可以监听按键" : "需要辅助功能权限",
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
        group(
            "显示位置",
            footer: "快捷键卡片不拦截点击；停留在上面的时长到后会淡出。"
        ) {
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
                title: "停留时长",
                subtitle: String(format: "%.0f 秒后淡出", settings.tools.keyDisplayDuration)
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
        page("录屏时的摄像头画中画：开关、权限、角落与尺寸。") {
            if isSelected(PageGroupID.cameraToggle) { cameraToggleGroup }
            if isSelected(PageGroupID.cameraPlacement) { cameraPlacementGroup }
        }
    }

    private var cameraToggleGroup: some View {
        group(
            "开关与权限",
            footer: "画中画在录屏时自然进入画面；截图和滚动截图会通过 ScreenCapture 的窗口排除机制把它排除。没有摄像头权限时不会反复弹窗，只在这里提示。"
        ) {
            GroupRow(
                symbol: "video.fill",
                color: .teal,
                title: "录屏时显示摄像头",
                subtitle: "开始录屏时自动出现在角落，停止时关闭；菜单里也可手动开关"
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
                title: "位置",
                subtitle: "四角任意一角，自动避开屏幕边缘"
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
                subtitle: "\(Int(settings.tools.cameraOverlaySizeValue.size.width)) × "
                    + "\(Int(settings.tools.cameraOverlaySizeValue.size.height)) pt"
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
