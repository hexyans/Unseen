import SwiftUI

/// The title and optional action share the top edge of the detail pane.
struct HomeDetailHeader: View {
    let title: String
    let symbol: String
    var action: HomeGlassButton?

    var body: some View {
        HStack(spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Image(systemName: symbol)
                    .font(HomeFont.body.weight(.medium))
                    .foregroundStyle(HomeInk.icon)
                    .frame(width: HomeLayout.glyph)
                    .accessibilityHidden(true)
                Text(title)
                    .font(HomeFont.heading)
                    .accessibilityAddTraits(.isHeader)
            }
            .fixedSize()
            .padding(.horizontal, Space.sm)
            .frame(height: HomeLayout.capsuleHeight)
            .modifier(FloatingGlassCapsule())

            if let action {
                Spacer(minLength: 0)
                action
                    .padding(.horizontal, HomeLayout.plateInset)
                    .modifier(FloatingGlassCapsule())
                    .help(action.help ?? action.title)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A full-height action for a standalone capsule or a group of preview buttons.
struct HomeGlassButton: View {
    let title: String
    let symbol: String?
    var compact = false
    var emphasized = false
    var help: String?
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.unit) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(HomeFont.metadata)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(HomeFont.metadata.weight(emphasized ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, compact && !emphasized ? Space.unit : Space.xs)
            .frame(height: HomeLayout.capsuleHeight)
            .background {
                Capsule(style: .continuous).fill(
                    isHovering ? SelectionStyle.fill : (emphasized ? SelectionStyle.hoverFill : Color.clear)
                )
                .padding(.vertical, HomeLayout.plateInset)
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(SelectionStyle.hoverAnimation) { isHovering = hovering }
        }
    }
}

/// Keep the glass outside the scroll view so it stays aligned and its shadow is not clipped.
struct HomeDetailPage<Header: View, Content: View>: View {
    var maxWidth: CGFloat = 720
    let header: Header
    @ViewBuilder var content: Content

    var body: some View {
        // Match the first row in HomeGroupList below its column header.
        VStack(alignment: .leading, spacing: Space.sm) {
            header.padding(.horizontal, HomeLayout.columnInset)
            SettingsScrollView {
                VStack(alignment: .leading, spacing: Space.lg) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, HomeLayout.columnInset)
                    .padding(.bottom, Space.xl)
            }
        }
        .frame(maxWidth: maxWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
