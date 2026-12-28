import CoreGraphics

/// AX and Quartz use the primary display's top-left origin, AppKit its
/// bottom-left. This reflection is its own inverse on every display. Coordinates
/// are global points, independent of each display's backing scale.
enum DisplayCoordinates {
    /// Prefer the half-open hit. At a seam's outer end, keep the owner of
    /// the shared axis instead of jumping back to a screen's top-right corner.
    static func screen<Screen>(at point: CGPoint, in screens: [Screen], frame: (Screen) -> CGRect) -> Screen? {
        var top: Screen?, right: Screen?, corner: Screen?
        for screen in screens {
            let bounds = frame(screen)
            if bounds.contains(point) { return screen }
            guard !bounds.isEmpty, point.x >= bounds.minX, point.x <= bounds.maxX,
                  point.y >= bounds.minY, point.y <= bounds.maxY else { continue }
            if point.x < bounds.maxX {
                top = top ?? screen
            } else if point.y < bounds.maxY {
                right = right ?? screen
            } else {
                corner = corner ?? screen
            }
        }
        // At an L-shaped junction keep x on its normal side if both edges qualify.
        return top ?? right ?? corner
    }

    static func flip(_ point: CGPoint, primaryMaxY: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryMaxY - point.y)
    }

    static func flip(_ rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryMaxY - rect.maxY, width: rect.width, height: rect.height)
    }
}
