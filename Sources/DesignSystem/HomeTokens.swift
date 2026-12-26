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

/// Keep the saved 1020 pt window's 568 pt detail pane and the two fixed columns.
enum MainColumnMetrics {
    static let navigation: CGFloat = 152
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
    static let actionHeight = Space.xxl
    static let capsuleHeight = actionHeight + 2 * plateInset
    static let actionBarHeight = capsuleHeight + 2 * columnInset
    static let previewHeaderHeight = capsuleHeight + 2 * columnInset
    static let searchHeight = Space.xxl
    static let rowGap = Space.xs
    static let historyTextStart = plateInset + Space.xs + thumbnail + rowGap
    static let fileTextStart = Space.md + fileIcon + rowGap
    static let line: CGFloat = 1
    static let transition = Animation.snappy(duration: 0.2)
}

enum HomeInk {
    static let columnStroke = Color.primary.opacity(0.10)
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
    static let filter = Color.primary.opacity(0.055)
    static let fieldStroke = Color.primary.opacity(0.05)
}

enum HomeFont {
    static let heading = Font.system(size: 15, weight: .semibold)
    static let body = Font.system(size: 13)
    static let label = Font.system(size: 12)
    static let icon = Font.system(size: 12, weight: .medium)
    static let metadata = Font.system(size: 11)
    static let caption = Font.system(size: 10)
    static let smallIcon = Font.system(size: 9)
    static let emptyState = Font.system(size: 26)
    static let pinTitle = Font.system(size: 12.5)
    static let pinDetail = Font.system(size: 10.5)
    static let compactCount = smallIcon.weight(.medium)
    static let badge = caption.weight(.medium)

    static func row(selected: Bool) -> Font {
        label.weight(selected ? .semibold : .regular)
    }
}
