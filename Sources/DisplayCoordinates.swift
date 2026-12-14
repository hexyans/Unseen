import CoreGraphics

/// AX and Quartz use the primary display's top-left origin, AppKit its
/// bottom-left. This reflection is its own inverse on every display. Coordinates
/// are global points, independent of each display's backing scale.
enum DisplayCoordinates {
    static func flip(_ point: CGPoint, primaryMaxY: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryMaxY - point.y)
    }

    static func flip(_ rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryMaxY - rect.maxY, width: rect.width, height: rect.height)
    }
}
