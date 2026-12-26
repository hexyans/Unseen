import SwiftUI

struct HomeColumnHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: Space.xs) {
            Text(title).font(HomeFont.heading).lineLimit(1)
            Spacer(minLength: Space.unit)
            trailing().font(HomeFont.caption).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
    }
}

struct HomeGroupList<Rows: View>: View {
    @ViewBuilder var rows: () -> Rows

    var body: some View {
        ScrollView {
            VStack(spacing: Space.unit, content: rows)
                .padding(HomeLayout.columnInset)
        }
    }
}

struct HomeNavigationRow<Trailing: View>: View {
    let symbol: String
    let title: String
    let selected: Bool
    var compact = false
    var tint: Color?
    let action: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        Button {
            withAnimation(HomeLayout.transition, action)
        } label: {
            HStack(spacing: HomeLayout.rowGap) {
                Image(systemName: symbol)
                    .font(HomeFont.icon)
                    .foregroundStyle(selected ? Color.primary : (tint ?? Color.secondary))
                    .frame(width: HomeLayout.glyph)
                Text(title)
                    .font(HomeFont.row(selected: selected))
                    .lineLimit(1)
                Spacer(minLength: Space.unit)
                trailing()
            }
            .padding(.horizontal, Space.xs)
            .padding(.vertical, compact ? Space.unit : Space.xs)
            .frame(minHeight: HomeLayout.navigationHeight)
            .foregroundStyle(Color.primary)
            .background(SelectionBackground(selected: selected, cornerRadius: HomeSurface.plate.radius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverHighlight(isSelected: selected, cornerRadius: HomeSurface.plate.radius)
    }
}

extension View {
    func floatingCard(backgroundStyle: AppBackgroundStyle) -> some View {
        let shape = HomeSurface.column.shape
        return clipShape(shape)
            .background {
                // Lift the backing only. Text and icons must not cast shadows.
                PanelBackground(shape: shape, style: backgroundStyle, stroke: HomeInk.columnStroke)
                    .shadow(color: backgroundStyle == .solid ? .black.opacity(0.12) : .clear,
                            radius: Space.unit, y: Space.unit / 2)
            }
    }

    func homePlate<Fill: View>(
        surface: HomeSurface = .plate,
        stroke: Color = HomeInk.plateStroke,
        @ViewBuilder fill: () -> Fill
    ) -> some View {
        background(content: fill)
            .clipShape(surface.shape)
            .overlay(surface.shape.strokeBorder(stroke, lineWidth: HomeLayout.line))
    }
}
