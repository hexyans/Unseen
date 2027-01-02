import SwiftUI

struct HomeColumnHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: Space.xs) {
            Text(title).font(HomeFont.heading).lineLimit(1)
            Spacer(minLength: Space.unit)
            trailing().font(HomeFont.metadata.monospacedDigit()).foregroundStyle(HomeInk.supporting)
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
            // Reserve the gap once. Two extra stack gaps around the spacer
            // would push a five-digit history count out of the sidebar.
            HStack(spacing: 0) {
                Image(systemName: symbol)
                    .font(HomeFont.icon)
                    .foregroundStyle(selected ? Color.primary : (tint ?? HomeInk.icon))
                    .frame(width: HomeLayout.glyph)
                    .padding(.trailing, compact ? Space.unit : HomeLayout.rowGap)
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

/// Shared material for floating controls and readouts on the window canvas.
struct FloatingGlassCapsule: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    private let shape = Capsule(style: .continuous)

    private var harbor: HarborColors? {
        guard AppearanceRuntime.theme.palette == .harbor else { return nil }
        return scheme == .dark ? .night : .day
    }

    private var isOpaqueSurface: Bool {
        reduceTransparency || AppearanceRuntime.backgroundStyle == .solid
    }

    func body(content: Content) -> some View {
        content.background {
            baseSurface
                .overlay { tintOverlay }
                .overlay { borderStroke }
                .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.08),
                        radius: Space.xs, y: Space.unit / 2)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var baseSurface: some View {
        if isOpaqueSurface {
            if let harbor {
                shape.fill(Color(nsColor: harbor.panel))
            } else {
                shape.fill(Color(nsColor: GlassSurfaceFactory.adaptiveCardColor))
                    .overlay {
                        if scheme == .dark {
                            shape.fill(.white.opacity(0.03))
                        }
                    }
            }
        } else if #available(macOS 26, *), AppearanceRuntime.useGlass {
            shape.fill(.clear).glassEffect(.clear, in: shape)
        } else {
            shape.fill(.ultraThinMaterial)
        }
    }

    @ViewBuilder
    private var tintOverlay: some View {
        if !isOpaqueSurface {
            if let harbor {
                shape.fill(Color(nsColor: harbor.panel).opacity(scheme == .dark ? 0.68 : 0.55))
            } else if scheme == .dark {
                shape.fill(Color(nsColor: GlassSurfaceFactory.adaptiveCardColor).opacity(0.58))
            } else {
                GlassCapsuleTint().opacity(0.28).clipShape(shape)
            }
        }
    }

    @ViewBuilder
    private var borderStroke: some View {
        if let harbor {
            shape.strokeBorder(
                harbor.border.opacity(isOpaqueSurface ? 1 : (scheme == .dark ? 0.90 : 0.85)),
                lineWidth: HomeLayout.line
            )
        } else if isOpaqueSurface {
            shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: HomeLayout.line)
        } else if scheme == .dark {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.05)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: HomeLayout.line
            )
        } else {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.50), .primary.opacity(0.10)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: HomeLayout.line
            )
        }
    }
}

/// The shared window color or translucent inset wash under a glass capsule.
struct GlassCapsuleTint: View {
    var body: some View {
        if AppearanceRuntime.backgroundStyle == .solid {
            Color(nsColor: WindowMaterialTint.solidColor)
        } else {
            GlassWash.fill(GlassWash.inset)
        }
    }
}
