import AppKit
import SwiftUI

extension SettingsView {
    // MARK: - 外观

    var appearanceTab: some View {
        page {
            if isSelected(PageGroupID.theme) { appearanceTopicGroup }
            if isSelected(PageGroupID.iconColour) { iconColourGroup }
        }
    }

    private var iconColourGroup: some View {
        group("图标") {
            GroupRow(
                symbol: "paintbrush.fill",
                color: .gray,
                title: "图标样式"
            ) {
                NeutralSegmentedControl(
                    items: [true, false],
                    selection: binding(\.monochromeIcons),
                    title: { $0 ? "单色" : "彩色" }
                )
            }
        }
    }

    private var appearanceTopicGroup: some View {
        group("主题") {
            GroupRow(symbol: "circle.lefthalf.filled", color: .gray, title: "明暗模式") {
                NeutralSegmentedControl(
                    items: AppAppearanceTheme.Mode.allCases,
                    selection: binding(\.appearanceTheme.mode),
                    title: { $0.rawValue }
                )
            }
            GroupDivider()
            GroupRow(symbol: "paintpalette", color: .gray, title: "配色") {
                NeutralSegmentedControl(
                    items: AppAppearanceTheme.Palette.allCases,
                    selection: binding(\.appearanceTheme.palette),
                    title: { $0.rawValue }
                )
            }
            GroupDivider()
            GroupRow(
                symbol: "square.on.square",
                color: .blue,
                title: "窗口背景"
            )
            HStack(spacing: 14) {
                ForEach(AppBackgroundStyle.allCases) { style in
                    MaterialPreview(
                        style: style,
                        selected: settings.backgroundStyleValue == style
                    ) {
                        settings.backgroundStyle = style.rawValue
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)

            GroupDivider()

            VStack(alignment: .leading, spacing: 12) {
                opacitySlider(
                    label: Self.appearanceOpacityLabels[0],
                    detail: "磨砂背景上的底色",
                    value: binding(\.glassOpacity),
                    isEnabled: !isSolidBackground
                )
                opacitySlider(
                    label: Self.appearanceOpacityLabels[1],
                    detail: "左侧两栏及分组、列表的底色",
                    value: binding(\.panelOpacity),
                    isEnabled: !isSolidBackground
                )
                if isSolidBackground {
                    Text(Self.appearanceSolidOpacityNote)
                        .font(HomeFont.label)
                        .lineSpacing(HomeLayout.noteLineSpacing)
                        .foregroundStyle(HomeInk.supporting)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .help(Self.appearanceOpacityFooter)
        }
    }

    /// 风格 == 实色: no glass layer anywhere, so both sliders are meaningless.
    private var isSolidBackground: Bool {
        settings.backgroundStyleValue == .solid
    }

    /// Keep the name and readout intact when the description needs another line.
    private func opacitySlider(
        label: String,
        detail: String,
        value: Binding<Double>,
        isEnabled: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label)
                    .font(HomeFont.body)
                    .fixedSize()
                Text(detail)
                    .font(HomeFont.label)
                    .foregroundStyle(HomeInk.secondary)
                    .lineSpacing(HomeLayout.noteLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(Self.percentLabel(value.wrappedValue))
                    .font(HomeFont.label.monospacedDigit())
                    .fixedSize()
                    .foregroundStyle(HomeInk.supporting)
            }
            AppearanceOpacitySlider(value: value, label: label, isEnabled: isEnabled)
                .frame(height: 16)
        }
        .opacity(isEnabled ? 1 : 0.45)
        .help("\(label)：0% 底色最淡，100% 底色最浓")
    }

    /// The two slider names, in draw order. Data, not literals inside the body,
    /// so the self test can pin that the names are distinct and layer-specific
    /// without scraping SwiftUI text.
    static let appearanceOpacityLabels = ["背景不透明度", "板块不透明度"]

    /// Additional context for the two controls, available on hover.
    static let appearanceOpacityFooter =
        "背景不透明度调整磨砂上的底色，板块不透明度调整卡片与列表。实色下两个滑条停用。"

    /// The line shown under the sliders while 风格 is 实色.
    static let appearanceSolidOpacityNote =
        "实色下已禁用不透明度调节。"
}

private struct MaterialPreview: View {
    @State private var hovering = false
    let style: AppBackgroundStyle
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    WindowMaterialSample(style: style)
                    VStack(spacing: 0) {
                        HStack(spacing: 3) {
                            Circle().fill(.red).frame(width: 5, height: 5)
                            Circle().fill(.yellow).frame(width: 5, height: 5)
                            Circle().fill(.green).frame(width: 5, height: 5)
                            Spacer()
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        Spacer()
                    }
                }
                .frame(width: 92, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                )
                Text(style.title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : HomeInk.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background {
                        SelectionBackground(selected: selected, hovered: hovering, cornerRadius: 6)
                    }
            }
            .padding(5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(SelectionStyle.hoverAnimation, value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(style.detail)
    }
}
