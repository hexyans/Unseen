import AppKit
import SwiftUI

extension SettingsView {
    // MARK: - 截图

    var regionCaptureTab: some View {
        page {
            if isSelected(PageGroupID.captureDefault) { captureDefaultGroup }
            if isSelected(PageGroupID.regionHotKey) { regionHotKeyGroup }
            if isSelected(PageGroupID.regionBehavior) { regionBehaviorGroup }
            if isSelected(PageGroupID.screenshotOutput) { screenshotOutputGroup }
            if isSelected(PageGroupID.beautifyCapture) { beautifyCaptureGroup }
        }
    }

    private var captureDefaultGroup: some View {
        GroupSlab {
            GroupRow(
                symbol: "rectangle.dashed",
                color: .green,
                title: "默认截图模式"
            ) {
                NeutralSegmentedControl(
                    items: CaptureMode.allCases,
                    selection: Binding(
                        get: { settings.capture.defaultCaptureModeValue },
                        set: { settings.capture.defaultCaptureMode = $0.rawValue }
                    ),
                    title: { mode in
                        switch mode {
                        case .region: "截图"
                        case .window: "窗口"
                        case .fullScreen: "全屏"
                        }
                    }
                )
                .fixedSize()
            }
        }
    }

    private var regionHotKeyGroup: some View {
        group("快捷键") {
            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "启用区域截图快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.screenshotHotKeyEnabled },
                    set: {
                        settings.shortcuts.screenshotHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "camera.viewfinder",
                color: .green,
                title: "区域截图",
                subtitle: "空格复制，回车保存"
            ) {
                shortcutRecorder(.region)
            }

        }
    }

    private var regionBehaviorGroup: some View {
        group("框选行为") {
            GroupRow(
                symbol: "plus.viewfinder",
                color: .mint,
                title: "显示十字线"
            ) {
                toggle(binding(\.capture.showCrosshair))
            }

            GroupDivider()

            GroupRow(
                symbol: "plus.magnifyingglass",
                color: .indigo,
                title: "显示放大镜",
                subtitle: "显示指针附近的像素和色值"
            ) {
                toggle(binding(\.capture.showLoupe))
            }

            GroupDivider()

            GroupRow(symbol: "cursorarrow", color: .teal, title: "截取光标") {
                toggle(binding(\.capture.cursor))
            }

            GroupDivider()

            GroupRow(
                symbol: "wand.and.stars",
                color: .indigo,
                title: "自动开启智能打码",
                subtitle: "框选后在本机识别敏感信息，确认后打码"
            ) {
                toggle(binding(\.capture.autoPrivacyScan))
                    .accessibilityLabel("自动开启智能打码")
            }

            GroupDivider()

            GroupRow(
                symbol: "speaker.wave.2.fill",
                color: .purple,
                title: "截图提示音"
            ) {
                toggle(binding(\.capture.sound))
            }
        }
    }

    private var screenshotOutputGroup: some View {
        group(
            "保存 & 动作",
            footer: "保存位置和格式适用于所有截图。开启同时拷贝后，截图也会进入剪贴板历史。"
        ) {
            GroupRow(symbol: "doc.badge.gearshape", color: .blue, title: "保存格式") {
                NeutralSegmentedControl(
                    items: ["png", "jpg"],
                    selection: binding(\.capture.format),
                    title: { $0 == "png" ? "PNG" : "JPEG" }
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "doc.on.clipboard",
                color: .gray,
                title: "保存时同时拷贝"
            ) {
                toggle(binding(\.capture.saveAlsoCopy))
            }

            GroupDivider()

            GroupRow(
                symbol: "folder.fill",
                color: .indigo,
                title: "保存位置"
            ) {
                HStack(spacing: 8) {
                    NeutralCapsuleMenu(
                        items: Self.directorySelections,
                        selection: captureDirectorySelection,
                        title: directoryTitle(for:),
                        width: 112,
                        help: "选择默认保存文件夹"
                    )
                    NeutralCapsuleButton(
                        title: "选择…",
                        help: "用文件夹面板选择保存位置"
                    ) {
                        chooseDirectory()
                    }
                }
            }

            GroupDivider()

            GroupRow(symbol: "text.alignleft", color: .gray, title: "路径", value: settings.captureDirectory.path)

            GroupDivider()

            // 导出图自身的外观（iShot 的 needFillet / needShadow）。These are
            // export-only: the capture overlay keeps showing raw pixels and no
            // selection border is ever rounded.
            GroupRow(
                symbol: "rectangle.roundedtop",
                color: .pink,
                title: "截图圆角",
                subtitle: "仅影响复制、保存和钉图"
            ) {
                toggle(binding(\.capture.cornerRadiusEnabled))
            }

            if settings.capture.cornerRadiusEnabled {
                GroupDivider()
                exportSlider(
                    title: "圆角半径",
                    value: binding(\.capture.cornerRadius),
                    range: 0...AppSettings.maxExportCornerRadius,
                    unit: "pt"
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "shadow",
                color: .purple,
                title: "截图阴影",
                subtitle: "导出时在图片四周添加阴影"
            ) {
                toggle(binding(\.capture.shadowEnabled))
            }

            if settings.capture.shadowEnabled {
                GroupDivider()
                GroupRow(
                    symbol: "circle.lefthalf.filled",
                    color: .purple,
                    title: "阴影外观",
                    subtitle: "浅色保留 PNG 透明背景，深色使用深灰底"
                ) {
                    NeutralSegmentedControl(
                        items: ScreenshotShadowStyle.allCases,
                        selection: binding(\.capture.shadowStyle),
                        title: { $0.title }
                    )
                }

                GroupDivider()
                exportSlider(
                    title: "阴影强度",
                    value: binding(\.capture.shadowSize),
                    range: 1...AppSettings.maxExportShadowSize,
                    unit: "pt"
                )
            }

            GroupDivider()

            // The old combined capture page owned this status; the page is now this
            // settings page, so the permission lives here (it applies to every
            // mode, and this is the page that owns the shared 保存 & 动作 rows).
            GroupRow(
                symbol: screenRecordingGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                color: screenRecordingGranted ? .green : .orange,
                title: "屏幕录制权限",
                subtitle: screenRecordingGranted ? nil : "截图需要此权限"
            ) {
                HStack(spacing: 8) {
                    NeutralCapsuleButton(
                        title: screenRecordingGranted ? "重新检查" : "请求权限",
                        symbol: "arrow.clockwise",
                        emphasis: .primary,
                        help: screenRecordingGranted ? "重新读取屏幕录制授权" : "向系统请求屏幕录制授权"
                    ) {
                        requestScreenRecordingPermission()
                    }
                    NeutralCapsuleButton(
                        title: "打开设置",
                        symbol: "gearshape",
                        help: "打开系统设置的屏幕录制面板"
                    ) {
                        ScreenCapture.openScreenRecordingSettings()
                    }
                    permissionStatusLabel(screenRecordingGranted)
                }
            }
        }
    }

    /// First-run path, shared by the 截图 page: ask the system, then reflect
    /// whatever the current state is. The coordinator also requests on start.
    private func requestScreenRecordingPermission() {
        if !ScreenCapture.hasScreenRecordingPermission {
            ScreenCapture.requestScreenRecordingPermission()
        }
        refreshPermissions()
    }

    /// One labelled slider row for the export-only 圆角 / 阴影 settings.
    private func exportSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        unit: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 8)
                Text("\(Int(value.wrappedValue.rounded())) \(unit)")
                    .font(.system(size: 11, design: .monospaced))
                    // The read-out is the only numeric feedback for the slider;
                    // `.tertiary` made it fade into the slab in dark.
                    .foregroundStyle(SupportingInk.text)
            }
            Slider(value: value, in: range)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var beautifyCaptureGroup: some View {
        group("套壳 / 美化") {
            GroupRow(
                symbol: "sparkles.rectangle.stack",
                color: .purple,
                title: "启用美化截图快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.beautifyHotKeyEnabled },
                    set: {
                        settings.shortcuts.beautifyHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "sparkles.rectangle.stack",
                color: .purple,
                title: "套壳 / 美化截图"
            ) {
                shortcutRecorder(.beautify)
            }
        }
    }

    // MARK: - 窗口截图

    var windowCaptureTab: some View {
        page {
            if isSelected(PageGroupID.windowHotKey) { windowHotKeyGroup }
        }
    }

    private var windowHotKeyGroup: some View {
        GroupSlab(footer: "窗口截图需单击确认。即时截图会直接截取指针下的窗口。") {
            GroupRow(
                symbol: "macwindow",
                color: .cyan,
                title: "启用窗口截图快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.windowHotKeyEnabled },
                    set: {
                        settings.shortcuts.windowHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "macwindow",
                color: .cyan,
                title: "窗口截图"
            ) {
                shortcutRecorder(.window)
            }

            GroupDivider()

            GroupRow(
                symbol: "macwindow.on.rectangle",
                color: .indigo,
                title: "启用即时窗口快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.instantWindowHotKeyEnabled },
                    set: {
                        settings.shortcuts.instantWindowHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "macwindow.on.rectangle",
                color: .indigo,
                title: "即时窗口截图"
            ) {
                shortcutRecorder(.instantWindow)
            }
        }
    }

    // MARK: - 固定大小截图

    var fixedSizeCaptureTab: some View {
        page {
            if isSelected(PageGroupID.fixedSizePreset) { fixedSizePresetGroup }
        }
    }

    private var fixedSizePresetGroup: some View {
        GroupSlab(footer: "菜单中的「预设区域尺寸截图」也使用此尺寸。") {
            GroupRow(
                symbol: "rectangle.dashed",
                color: .green,
                title: "预设尺寸",
                subtitle: "居中选区，仍可微调"
            ) {
                HStack(spacing: 5) {
                    TextField("宽", value: binding(\.capture.presetCaptureWidth), format: .number)
                        .multilineTextAlignment(.center)
                        .neutralCapsuleField(width: 58)
                    Text("×").foregroundStyle(.secondary)
                    TextField("高", value: binding(\.capture.presetCaptureHeight), format: .number)
                        .multilineTextAlignment(.center)
                        .neutralCapsuleField(width: 58)
                }
                .fixedSize()
            }
        }
    }

    // MARK: - 全屏截图

    var fullScreenCaptureTab: some View {
        page {
            if isSelected(PageGroupID.fullScreenHotKey) { fullScreenHotKeyGroup }
            if isSelected(PageGroupID.instantFeedback) { instantFeedbackGroup }
            if isSelected(PageGroupID.fullScreenDelay) { fullScreenDelayGroup }
        }
    }

    private var fullScreenHotKeyGroup: some View {
        GroupSlab(footer: "即时全屏直接截图，当前窗口保持焦点。") {
            GroupRow(
                symbol: "rectangle.inset.filled",
                color: .green,
                title: "启用全屏截图快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.fullScreenHotKeyEnabled },
                    set: {
                        settings.shortcuts.fullScreenHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "rectangle.inset.filled",
                color: .green,
                title: "全屏截图"
            ) {
                shortcutRecorder(.fullScreen)
            }

            GroupDivider()

            GroupRow(
                symbol: "bolt.fill",
                color: .yellow,
                title: "启用即时全屏快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.instantFullScreenHotKeyEnabled },
                    set: {
                        settings.shortcuts.instantFullScreenHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "bolt.fill",
                color: .yellow,
                title: "即时全屏截图"
            ) {
                shortcutRecorder(.instantFullScreen)
            }
        }
    }

    private var instantFeedbackGroup: some View {
        group(
            "即时反馈",
            footer: "适用于即时窗口截图和即时全屏截图。"
        ) {
            GroupRow(
                symbol: "speaker.wave.2.fill",
                color: .blue,
                title: "提示音"
            ) {
                toggle(binding(\.capture.instantCaptureSound))
            }

            GroupDivider()

            GroupRow(
                symbol: "circle.dotted",
                color: .pink,
                title: "视觉提示",
                subtitle: "在指针处闪烁提示"
            ) {
                toggle(binding(\.capture.instantCaptureVisualCue))
            }

            GroupDivider()

            GroupRow(
                symbol: "square.and.arrow.down",
                color: .green,
                title: "同时保存一份",
                subtitle: "复制的同时保存到截图文件夹"
            ) {
                toggle(binding(\.capture.instantCaptureAlsoSave))
            }
        }
    }

    private var fullScreenDelayGroup: some View {
        group(
            "延时截图",
            footer: "截取显示倒计时的屏幕，移动指针不会切换屏幕。"
        ) {
            GroupRow(
                symbol: "timer",
                color: .orange,
                title: "倒计时"
            ) {
                NeutralCapsuleMenu(
                    items: AppSettings.delayOptions,
                    selection: binding(\.capture.timeOfDelayScreenshots),
                    title: { "\($0) 秒" },
                    width: 92,
                    help: "选择延时截图的倒计时"
                )
            }
        }
    }
}
