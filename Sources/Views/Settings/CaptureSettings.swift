import AppKit
import SwiftUI

extension SettingsView {
    // MARK: - 截图

    var regionCaptureTab: some View {
        page("区域截图的快捷键与框选行为；保存位置与格式对所有截图生效。") {
            if isSelected(PageGroupID.captureDefault) { captureDefaultGroup }
            if isSelected(PageGroupID.regionHotKey) { regionHotKeyGroup }
            if isSelected(PageGroupID.regionBehavior) { regionBehaviorGroup }
            if isSelected(PageGroupID.screenshotOutput) { screenshotOutputGroup }
            if isSelected(PageGroupID.beautifyCapture) { beautifyCaptureGroup }
        }
    }

    private var captureDefaultGroup: some View {
        group(
            "默认模式",
            footer: "截图页会停在这个模式上；框选在确认之前一直可调。"
        ) {
            GroupRow(
                symbol: "rectangle.dashed",
                color: .green,
                title: "默认截图模式",
                subtitle: settings.capture.defaultCaptureModeValue.detail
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
        group(
            "快捷键",
            footer: "走系统 Hot Key API，不需要辅助功能权限。"
        ) {
            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "启用区域截图快捷键",
                subtitle: "关掉后区域截图只从菜单触发"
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
                subtitle: "框选任意区域，空格拷贝，回车保存"
            ) {
                shortcutRecorder(.region)
            }

        }
    }

    private var regionBehaviorGroup: some View {
        group(
            "框选行为",
            footer: "十字线只影响区域框选；截取光标决定截图里是否包含鼠标指针。"
        ) {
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
                subtitle: "框选时显示指针附近的像素和色值"
            ) {
                toggle(binding(\.capture.showLoupe))
            }

            GroupDivider()

            GroupRow(symbol: "cursorarrow", color: .teal, title: "截取光标") {
                toggle(binding(\.capture.cursor))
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
            footer: "回车或点击「保存」会写入截图文件夹。开启同时拷贝后，保存成功的图片也会进入剪贴板历史。"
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
                title: "保存时同时拷贝",
                subtitle: "保存截图后，立即可粘贴这张图片"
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
                subtitle: "只作用于拷贝 / 保存 / 钉图的导出图"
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
                subtitle: "在导出图四周留出投影空间，覆盖层预览不受影响"
            ) {
                toggle(binding(\.capture.shadowEnabled))
            }

            if settings.capture.shadowEnabled {
                GroupDivider()
                GroupRow(
                    symbol: "circle.lefthalf.filled",
                    color: .purple,
                    title: "阴影外观",
                    subtitle: "浅色保留 PNG 透明背景，深色使用不透明深灰底"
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
                subtitle: screenRecordingGranted ? "已授权，可以截图" : "未授权，截图会失败"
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
        group(
            "套壳 / 美化",
            footer: "框选后调留白、圆角、阴影；这个快捷键入口可以单独关掉。"
        ) {
            GroupRow(
                symbol: "sparkles.rectangle.stack",
                color: .purple,
                title: "启用美化截图快捷键",
                subtitle: "关掉后只从菜单「截图 → 套壳 / 美化」触发"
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
        page("窗口截图悬停高亮、单击确认；即时窗口不显示覆盖层、不抢焦点。") {
            if isSelected(PageGroupID.windowHotKey) { windowHotKeyGroup }
        }
    }

    private var windowHotKeyGroup: some View {
        group(
            "快捷键",
            footer: "窗口截图是悬停高亮、单击确认的覆盖层；即时窗口不显示覆盖层、不抢焦点。两项各自独立绑定。"
        ) {
            GroupRow(
                symbol: "macwindow",
                color: .cyan,
                title: "启用窗口截图快捷键",
                subtitle: "从菜单「截图 → 窗口截图」也能进入"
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
                title: "即时窗口截图",
                subtitle: "鼠标下最上层的窗口"
            ) {
                shortcutRecorder(.instantWindow)
            }
        }
    }

    // MARK: - 固定大小截图

    var fixedSizeCaptureTab: some View {
        page("固定宽高的居中选区，仍可微调。") {
            if isSelected(PageGroupID.fixedSizePreset) { fixedSizePresetGroup }
        }
    }

    private var fixedSizePresetGroup: some View {
        group(
            "预设尺寸",
            footer: "菜单「截图 → 预设区域尺寸截图」与截图页的固定大小模式都用这里的宽高。"
        ) {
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
        page("全屏截图的快捷键、即时截图的反馈，以及延时截图。") {
            if isSelected(PageGroupID.fullScreenHotKey) { fullScreenHotKeyGroup }
            if isSelected(PageGroupID.instantFeedback) { instantFeedbackGroup }
            if isSelected(PageGroupID.fullScreenDelay) { fullScreenDelayGroup }
        }
    }

    private var fullScreenHotKeyGroup: some View {
        group(
            "快捷键",
            footer: "全屏截图走模式入口；即时全屏不显示覆盖层、不抢焦点。两项各自独立绑定。"
        ) {
            GroupRow(
                symbol: "rectangle.inset.filled",
                color: .green,
                title: "启用全屏截图快捷键",
                subtitle: "从菜单「截图 → 全屏截图」也能进入"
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
            footer: "即时窗口与即时全屏共用这些反馈；区域 / 窗口覆盖层另有「截图提示音」。"
        ) {
            GroupRow(
                symbol: "speaker.wave.2.fill",
                color: .blue,
                title: "提示音",
                subtitle: "截完后播一下系统 Grab 声，默认开启"
            ) {
                toggle(binding(\.capture.instantCaptureSound))
            }

            GroupDivider()

            GroupRow(
                symbol: "circle.dotted",
                color: .pink,
                title: "视觉提示",
                subtitle: "鼠标处闪一圈细边，约 0.25 秒淡出；不拦截任何点击"
            ) {
                toggle(binding(\.capture.instantCaptureVisualCue))
            }

            GroupDivider()

            GroupRow(
                symbol: "square.and.arrow.down",
                color: .green,
                title: "同时保存一份",
                subtitle: "除剪贴板外，再静默写入保存位置的截图文件夹"
            ) {
                toggle(binding(\.capture.instantCaptureAlsoSave))
            }
        }
    }

    private var fullScreenDelayGroup: some View {
        group(
            "延时截图",
            footer: "倒计时结束后截取鼠标所在屏幕，菜单「截图 → 延时截图」触发。"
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
