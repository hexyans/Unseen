import AppKit
import SwiftUI

extension SettingsView {
    // MARK: - 滚图

    var scrollTab: some View {
        page {
            if isSelected(PageGroupID.scrollBehavior) { scrollBehaviorGroup }
            if isSelected(PageGroupID.scrollAlgorithm) { scrollAlgorithmGroup }
        }
    }

    private var scrollBehaviorGroup: some View {
        group("捕获") {
            GroupRow(
                symbol: "timer",
                color: .orange,
                title: "采样间隔",
                subtitle: "页面静止时的检查间隔"
            ) {
                NeutralSegmentedControl(
                    items: AppSettings.scrollCaptureIntervals,
                    selection: binding(\.capture.scrollCaptureInterval),
                    title: { $0 == 1.0 ? "1 秒" : "\(String(format: "%.2g", $0)) 秒" }
                )
                .fixedSize()
            }

            GroupDivider()

            GroupRow(
                symbol: "stop.circle",
                color: .red,
                title: "拼接帧数上限"
            ) {
                NeutralCapsuleMenu(
                    items: [50, 100, 200, 400, 800],
                    selection: binding(\.capture.scrollCaptureMaxFrames),
                    title: { "\($0) 帧" },
                    width: 100,
                    help: "首帧计一次。每个采样间隔内，长图有增长时再计一次。"
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "rectangle.topthird.inset.filled",
                color: .blue,
                title: "显示长图预览"
            ) {
                toggle(binding(\.capture.scrollCaptureShowsHUD))
            }

            GroupDivider()

            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "启用滚动截图快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.scrollHotKeyEnabled },
                    set: {
                        settings.shortcuts.scrollHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "滚动截图快捷键",
                subtitle: "再按一次结束并拼接"
            ) {
                shortcutRecorder(.scroll)
            }
        }
    }

    private var scrollAlgorithmGroup: some View {
        group(
            "拼接参数",
            footer: "固定的顶栏和底栏只保留一次。"
        ) {
            GroupRow(
                symbol: "square.grid.3x3",
                color: .teal,
                title: "每行采样点",
                subtitle: "根据选区宽度均匀采样",
                value: "\(ScrollStitcher.sampleColumns)"
            )

            GroupDivider()

            GroupRow(
                symbol: "square.stack.3d.up",
                color: .purple,
                title: "亮度比对采样行数",
                subtitle: "用于对齐滚动中的文字",
                value: "最多 \(ScrollStitcher.profileSampleRows)"
            )

            GroupDivider()

            GroupRow(
                symbol: "arrow.up.and.down",
                color: .indigo,
                title: "最小重叠",
                subtitle: "减少重复分隔线造成的误判",
                value: "\(ScrollStitcher.minimumOverlap) px"
            )

            GroupDivider()

            GroupRow(
                symbol: "equal.circle",
                color: .orange,
                title: "像素容差",
                subtitle: "忽略小于此值的色差",
                value: "\(ScrollStitcher.differenceTolerance) / 255"
            )

            GroupDivider()

            GroupRow(
                symbol: "arrow.up.to.line",
                color: .red,
                title: "输出高度上限",
                subtitle: "选区较宽时可能提前停止",
                value: "\(ScrollStitcher.maximumOutputHeight) px"
            )
        }
    }

    // MARK: - 录屏

    var recordingTab: some View {
        page {
            if isSelected(PageGroupID.recordingEncode) { recordingEncodeGroup }
            if isSelected(PageGroupID.recordingOutput) { recordingOutputGroup }
        }
    }

    private var recordingEncodeGroup: some View {
        group("编码") {
            GroupRow(symbol: "film.fill", color: .red, title: "格式") {
                NeutralSegmentedControl(
                    items: RecordingFormat.allCases.map(\.rawValue),
                    selection: binding(\.recording.format),
                    title: { RecordingFormat(rawValue: $0)?.title ?? $0 }
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "speedometer",
                color: .orange,
                title: "帧率"
            ) {
                NeutralCapsuleMenu(
                    items: RecordingConfiguration.frameRateOptions,
                    selection: binding(\.recording.frameRate),
                    title: { "\($0) fps" },
                    width: 100,
                    help: "选择录屏帧率"
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "gauge.with.dots.needle.67percent",
                color: .blue,
                title: "码率"
            ) {
                NeutralCapsuleMenu(
                    items: RecordingConfiguration.bitrateOptions,
                    selection: binding(\.recording.bitrate),
                    title: RecordingConfiguration.bitrateLabel,
                    width: 100,
                    help: "选择录屏码率"
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "speaker.wave.2.fill",
                color: .blue,
                title: "录制系统声音"
            ) {
                toggle(binding(\.recording.systemAudio))
            }

            GroupDivider()

            GroupRow(
                symbol: "mic.fill",
                color: .purple,
                title: "录制麦克风",
                subtitle: "需 macOS\u{00A0}15 或更高版本及麦克风权限"
            ) {
                toggle(binding(\.recording.microphone))
            }
        }
    }

    private var recordingOutputGroup: some View {
        group(
            "输出与权限",
            footer: "录制或暂停时，在任意应用中单按回车都会停止并保存录屏。"
        ) {
            GroupRow(
                symbol: "folder.fill",
                color: .indigo,
                title: "保存位置",
                subtitle: "与截图共用"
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

            GroupRow(
                symbol: screenRecordingGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                color: screenRecordingGranted ? .green : .orange,
                title: "屏幕录制权限",
                subtitle: screenRecordingGranted ? nil : "录屏需要此权限"
            ) {
                HStack(spacing: 8) {
                    NeutralCapsuleButton(
                        title: "检查",
                        symbol: "arrow.clockwise",
                        emphasis: .primary,
                        help: "重新读取屏幕录制授权"
                    ) {
                        refreshPermissions()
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

            GroupDivider()

            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "启用录屏快捷键"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.recordHotKeyEnabled },
                    set: {
                        settings.shortcuts.recordHotKeyEnabled = $0
                        model.hotKeySettingsDidChange()
                    }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "录屏快捷键",
                subtitle: "再次按下停止录制"
            ) {
                shortcutRecorder(.record)
            }
        }
    }
}
