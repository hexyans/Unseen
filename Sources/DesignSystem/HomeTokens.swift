import SwiftUI

enum Space {
    static let unit: CGFloat = 4
    static let xs = unit * 2
    static let sm = unit * 3
    static let md = unit * 4
    static let lg = unit * 5
    static let xl = unit * 6
    static let xxl = unit * 8
}

/// Keep the saved 1020 pt window's 576 pt detail pane and the two fixed columns.
enum MainColumnMetrics {
    static let navigation: CGFloat = 144
    static let middle: CGFloat = 260
    static let gutter = Space.sm
    static let outerPadding = Space.xs
}

/// Each edge owns both its padding and the radius of the resulting surface.
struct HomeSurface {
    let radius: CGFloat
    var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    func inset(by distance: CGFloat) -> Self {
        Self(radius: max(0, radius - distance))
    }

    static let window = Self(radius: Space.xl)
    static let column = window.inset(by: MainColumnMetrics.outerPadding)
    static let plate = column.inset(by: HomeLayout.columnInset)
    static let control = plate.inset(by: HomeLayout.plateInset)
}

enum HomeLayout {
    static let columnInset = Space.xs
    static let plateInset = Space.unit
    static let thumbnail: CGFloat = 28
    static let pinThumbnail: CGFloat = 34
    static let glyph: CGFloat = 16
    static let fileIcon: CGFloat = 24
    static let navigationHeight = Space.xl + Space.unit
    // Floating buttons occupy the full glass height. Only their highlights are inset.
    static let capsuleHeight = Space.xxl
    static let searchHeight = Space.xxl
    static let rowGap = Space.xs
    static let historyTextStart = plateInset + Space.xs + thumbnail + rowGap
    static let fileTextStart = Space.md + fileIcon + rowGap
    // Keep a line of prose near forty full-width characters as the window grows.
    static let readingWidth = HomeFont.readingSize * 40
    static let noteWidth = HomeFont.labelSize * 40
    static let noteLineSpacing = Space.unit / 2
    static let line: CGFloat = 1
    static let transition = Animation.snappy(duration: 0.2)
}

struct HarborColors {
    let canvas: NSColor
    let panel: NSColor
    let border: Color
    let field: Color
    let icon: Color
    let secondary: Color
    let hint: Color

    // Reserve the pale gray for nonessential hints. Metadata needs more
    // contrast at 11 pt, particularly over the selected row.
    static let day = HarborColors(
        canvas: 0xEFEFF3, panel: 0xFFFFFF, border: 0xEAEAEA, field: 0xF4F4F4,
        icon: 0x9E9E9E, secondary: 0x636366, hint: 0x999999
    )
    static let night = HarborColors(
        canvas: 0x101820, panel: 0x18222D, border: 0x213040, field: 0x213040,
        icon: 0xB1C3D5, secondary: 0xB1C3D5, hint: 0xB1C3D5
    )

    private init(canvas: UInt32, panel: UInt32, border: UInt32, field: UInt32,
                 icon: UInt32, secondary: UInt32, hint: UInt32) {
        func rgb(_ value: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                    blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        self.canvas = rgb(canvas)
        self.panel = rgb(panel)
        self.border = Color(nsColor: rgb(border))
        self.field = Color(nsColor: rgb(field))
        self.icon = Color(nsColor: rgb(icon))
        self.secondary = Color(nsColor: rgb(secondary))
        self.hint = Color(nsColor: rgb(hint))
    }
}

enum HomeInk {
    @MainActor static var icon: Color { AppearanceRuntime.harbor?.icon ?? .secondary }
    @MainActor static var hint: AnyShapeStyle {
        if let colors = AppearanceRuntime.harbor { return AnyShapeStyle(colors.hint) }
        return AnyShapeStyle(.tertiary)
    }
    @MainActor static var secondary: Color { AppearanceRuntime.harbor?.secondary ?? .secondary }
    @MainActor static var supporting: Color { AppearanceRuntime.harbor?.secondary ?? SupportingInk.text }
    @MainActor static var groupIcon: Color { AppearanceRuntime.harbor?.secondary ?? .primary.opacity(0.75) }
    @MainActor static var groupDivider: Color { AppearanceRuntime.harbor?.border ?? plateStroke }
    @MainActor static var columnStroke: Color { AppearanceRuntime.harbor?.border ?? .primary.opacity(0.10) }
    static let plateStroke = Color.primary.opacity(0.07)
    static let primaryAction = Color.primary.opacity(0.10)
    static let imageStroke = Color.primary.opacity(0.14)
    static let imageShadow = Color.black.opacity(0.45)
    static let thumbnailStroke = Color.secondary.opacity(0.25)
    static let pinPlaceholder = Color.secondary.opacity(0.12)
    static let shortcutSelected = Color.primary.opacity(0.9)
    static let shortcutIdle = Color.secondary.opacity(0.8)
    static let placeholder = Color.secondary.opacity(0.10)
    static let symbol = Color.secondary.opacity(0.14)
    static let badge = Color.primary.opacity(0.7)
    @MainActor static var filter: Color { AppearanceRuntime.harbor?.field ?? .primary.opacity(0.055) }
    @MainActor static var search: Color { AppearanceRuntime.harbor?.field ?? SelectionStyle.hoverFill }
    static let fieldStroke = Color.primary.opacity(0.05)
}

enum HomeFont {
    static let readingSize: CGFloat = 15
    static let labelSize: CGFloat = 12
    static let reading = Font.system(size: readingSize)
    static let heading = reading.weight(.semibold)
    static let body = Font.system(size: 13)
    static let label = Font.system(size: labelSize)
    static let icon = Font.system(size: 12, weight: .medium)
    static let metadata = Font.system(size: 11)
    static let caption = Font.system(size: 10)
    static let smallIcon = Font.system(size: 9)
    static let emptyState = Font.system(size: 26)
    static let pinTitle = body.monospacedDigit()
    static let pinDetail = metadata.monospacedDigit()
    static let compactCount = smallIcon.weight(.medium).monospacedDigit()
    static let badge = caption.weight(.medium).monospacedDigit()

    static func row(selected: Bool) -> Font {
        label.weight(selected ? .semibold : .regular)
    }
}
