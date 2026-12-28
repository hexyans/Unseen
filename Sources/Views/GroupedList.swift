import AppKit
import SwiftUI

private enum GroupMetrics {
    static let inset: CGFloat = 14
    static let icon: CGFloat = 26
    static let gap: CGFloat = 11
    static let textStart = inset + icon + gap
}

/// Detail groups sit on the window canvas. Only the backing is softened.
struct DetailGroupSurface: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    let style: AppBackgroundStyle

    func body(content: Content) -> some View {
        let shape = HomeSurface(radius: Space.sm).shape
        let increased = contrast == .increased
        content
            .clipShape(shape)
            .background {
                PanelBackground(
                    shape: shape, style: style, wash: GlassWash.slab,
                    stroke: increased ? SelectionStyle.stroke : .clear
                )
                .opacity(style == .solid && !increased ? 0.75 : 1)
            }
    }
}

struct GroupHeader: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(HomeFont.body.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, Space.unit)
            .padding(.bottom, 6)
    }
}

/// Rounded container that visually groups its rows.
struct GroupSlab<Content: View>: View {
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            VStack(spacing: 0) {
                content
            }
            .modifier(DetailGroupSurface(style: AppearanceRuntime.backgroundStyle))
            .background {
                GroupSlabMarker()
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
            }

            if let footer {
                Text(footer)
                    .font(HomeFont.label)
                    .lineSpacing(HomeLayout.noteLineSpacing)
                    // The footer explains what the slab does; at `.tertiary`
                    // it read as a smudge on the dark wash.
                    .foregroundStyle(HomeInk.supporting)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: HomeLayout.noteWidth, alignment: .leading)
                    .padding(.horizontal, Space.unit)
            }
        }
    }
}

/// Invisible marker that makes "this settings page really draws a GroupSlab"
/// assertable from the offline test. A custom NSView class survives SwiftUI's
/// opaque view erasure; nothing else is observable from outside.
struct GroupSlabMarker: NSViewRepresentable {
    func makeNSView(context: Context) -> GroupSlabMarkerView { GroupSlabMarkerView() }
    func updateNSView(_ nsView: GroupSlabMarkerView, context: Context) {}
}

final class GroupSlabMarkerView: NSView {
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}


/// A hairline that starts where the title starts, the way iOS insets them.
struct GroupDivider: View {
    var body: some View {
        Rectangle()
            .fill(HomeInk.groupDivider)
            .frame(height: HomeLayout.line)
            .padding(.leading, GroupMetrics.textStart)
    }
}

extension EnvironmentValues {
    @Entry var usesAdaptiveSettingsRows = false
}

/// Keeps each control in the same view hierarchy when resizing the settings window.
private struct SettingsRowLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let layout = measure(subviews, width: proposal.width)
        return CGSize(width: layout.width, height: layout.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = measure(subviews, width: bounds.width)
        let labelY = layout.stacked ? bounds.minY : bounds.midY - layout.label.height / 2
        let controlsY = layout.stacked ? bounds.maxY - layout.controls.height : bounds.midY - layout.controls.height / 2
        subviews[0].place(at: CGPoint(x: bounds.minX, y: labelY), proposal: ProposedViewSize(layout.label))
        subviews[1].place(at: CGPoint(x: bounds.maxX - layout.controls.width, y: controlsY), proposal: ProposedViewSize(layout.controls))
    }

    private func measure(_ subviews: Subviews, width proposed: CGFloat?) -> (width: CGFloat, height: CGFloat, label: CGSize, controls: CGSize, stacked: Bool) {
        let idealLabel = subviews[0].sizeThatFits(.unspecified)
        let idealControls = subviews[1].sizeThatFits(.unspecified)
        let gap: CGFloat = idealControls.width > 0 ? 22 : 0
        let naturalWidth = idealLabel.width + gap + idealControls.width
        let width = proposed.flatMap { $0.isFinite ? $0 : nil } ?? naturalWidth
        let controls = subviews[1].sizeThatFits(ProposedViewSize(width: min(width, idealControls.width), height: nil))
        let remaining = width - controls.width - gap
        // Reserve enough space for the icon and a readable run of label text.
        let stacked = gap > 0 && remaining < min(144, idealLabel.width)
        let label = subviews[0].sizeThatFits(ProposedViewSize(width: stacked ? width : max(0, remaining), height: nil))
        let height = stacked ? label.height + 7 + controls.height : max(label.height, controls.height)
        return (width, height, label, controls, stacked)
    }
}

/// One row: coloured glyph, title (and optional second line), trailing value
/// and/or chevron, optionally a control.
struct GroupRow<Trailing: View>: View {
    var symbol: String?
    /// When set, a small preview image replaces the SF Symbol glyph.
    var thumbnail: NSImage?
    var color: Color = .accentColor
    var title: String
    var subtitle: String?
    var value: String?
    var showsChevron: Bool = false
    var isEnabled: Bool = true
    var action: (() -> Void)?
    @ViewBuilder var trailing: Trailing
    @Environment(\.usesAdaptiveSettingsRows) private var adaptive
    @Environment(\.colorSchemeContrast) private var contrast

    /// A row earns hover feedback only when it can actually be operated:
    /// either the whole row is a button (`action`), or it carries a control in
    /// its trailing area. Read-only rows (版本号, 辅助功能 state with no button)
    /// stay flat so the wash never promises a click that does not exist.
    private var isHoverable: Bool {
        isEnabled && (action != nil || Trailing.self != EmptyView.self)
    }

    private var rowLabel: some View {
        HStack(spacing: GroupMetrics.gap) {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: GroupMetrics.icon, height: GroupMetrics.icon)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
                    )
                    .opacity(isEnabled ? 1 : 0.4)
            } else if let symbol {
                // Colour is opt-in: by default the palette stays quiet so the
                // only strong colour on screen is the current selection.
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(AppearanceRuntime.monochromeIcons
                          ? AnyShapeStyle(Color.primary.opacity(contrast == .increased ? 0.13 : 0.07))
                          : AnyShapeStyle(color.gradient))
                    .frame(width: GroupMetrics.icon, height: GroupMetrics.icon)
                    .overlay(
                        Image(systemName: symbol)
                            .font(.system(size: 13, weight: AppearanceRuntime.monochromeIcons ? .medium : .semibold))
                            .foregroundStyle(AppearanceRuntime.monochromeIcons
                                             ? HomeInk.groupIcon
                                             : Color.white)
                    )
                    .opacity(isEnabled ? 1 : 0.4)
            }

            VStack(alignment: .leading, spacing: adaptive ? Space.unit : 1) {
                Text(title)
                    .font(HomeFont.body)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(adaptive ? HomeFont.label : HomeFont.metadata)
                        .foregroundStyle(HomeInk.secondary)
                        .lineSpacing(HomeLayout.noteLineSpacing)
                        .lineLimit(adaptive ? nil : 1)
                }
            }

        }
    }

    private var accessories: some View {
        HStack(spacing: GroupMetrics.gap) {
            trailing

            if let value {
                Text(value)
                    .font(HomeFont.label.monospacedDigit())
                    .foregroundStyle(HomeInk.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    var body: some View {
        let row = Group {
            if adaptive {
                SettingsRowLayout {
                    rowLabel
                    accessories
                }
            } else {
                HStack(spacing: GroupMetrics.gap) {
                    rowLabel
                    Spacer(minLength: 10)
                    accessories
                }
            }
        }
        .padding(.horizontal, GroupMetrics.inset)
        .padding(.vertical, subtitle == nil ? 9 : 7)
        .frame(minHeight: 40)
        .contentShape(Rectangle())
        .hoverHighlight(isEnabled: isHoverable)
        .opacity(isEnabled ? 1 : 0.5)

        if let action {
            Button(action: action) { row }
                .buttonStyle(.plain)
        } else {
            row
        }
    }
}

extension GroupRow where Trailing == EmptyView {
    init(
        symbol: String? = nil,
        thumbnail: NSImage? = nil,
        color: Color = .accentColor,
        title: String,
        subtitle: String? = nil,
        value: String? = nil,
        showsChevron: Bool = false,
        isEnabled: Bool = true,
        action: (() -> Void)? = nil
    ) {
        self.init(
            symbol: symbol,
            thumbnail: thumbnail,
            color: color,
            title: title,
            subtitle: subtitle,
            value: value,
            showsChevron: showsChevron,
            isEnabled: isEnabled,
            action: action,
            trailing: { EmptyView() }
        )
    }
}
