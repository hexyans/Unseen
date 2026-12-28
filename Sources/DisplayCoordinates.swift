import CoreGraphics

/// AX and Quartz use the primary display's top-left origin, AppKit its
/// bottom-left. This reflection is its own inverse on every display. Coordinates
/// are global points, independent of each display's backing scale.
enum DisplayCoordinates {
    /// Prefer the half-open hit on a shared boundary. Only use an inclusive
    /// top or right edge when no other display owns the point.
    static func screen<Screen>(at point: CGPoint, in screens: [Screen], frame: (Screen) -> CGRect) -> Screen? {
        var outerEdge: Screen?
        for screen in screens {
            let bounds = frame(screen)
            if bounds.contains(point) { return screen }
            if outerEdge == nil, !bounds.isEmpty,
               point.x >= bounds.minX, point.x <= bounds.maxX,
               point.y >= bounds.minY, point.y <= bounds.maxY {
                outerEdge = screen
            }
        }
        return outerEdge
    }

    static func flip(_ point: CGPoint, primaryMaxY: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryMaxY - point.y)
    }

    static func flip(_ rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryMaxY - rect.maxY, width: rect.width, height: rect.height)
    }
}
