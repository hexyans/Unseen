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
    private let shape = Capsule(style: .continuous)

    func body(content: Content) -> some View {
        content.background {
            Group {
                if reduceTransparency {
                    shape.fill(Color(nsColor: AppearanceRuntime.harbor?.panel ?? .windowBackgroundColor))
                } else if #available(macOS 26, *), AppearanceRuntime.useGlass {
                    shape.fill(.clear).glassEffect(.regular, in: shape)
                } else {
                    shape.fill(.regularMaterial)
                }
            }
            .overlay {
                if let harbor = AppearanceRuntime.harbor {
                    shape.fill(Color(nsColor: harbor.panel).opacity(0.44))
                    shape.fill(.white.opacity(0.06))
                } else {
                    GlassCapsuleTint().opacity(0.18).clipShape(shape)
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.38), .primary.opacity(0.08), .white.opacity(0.16)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: HomeLayout.line
                )
            }
            .shadow(color: .black.opacity(0.18), radius: Space.xs, y: Space.unit)
            .allowsHitTesting(false)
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
