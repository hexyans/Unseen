import CoreGraphics

enum WindowPlacementZone: CaseIterable {
    case topLeft, top, topRight
    case left, center, maximize, right
    case bottomLeft, bottom, bottomRight

    var supportsCycle: Bool {
        switch self {
        case .top, .bottom, .left, .right: true
        default: false
        }
    }

    func title(cycle: Int) -> String {
        guard supportsCycle else { return title }
        let step = max(0, cycle) % 3
        guard step != 0 else { return title }
        let fraction = step == 1 ? "1/3" : "2/3"
        switch self {
        case .top: return "上方 \(fraction) 宽"
        case .bottom: return "下方 \(fraction) 宽"
        default: return "\(title.prefix(1)) \(fraction)"
        }
    }

    var title: String {
        switch self {
        case .topLeft: "左上角"
        case .top: "上方居中"
        case .topRight: "右上角"
        case .left: "左半屏"
        case .center: "居中"
        case .maximize: "最大化"
        case .right: "右半屏"
        case .bottomLeft: "左下角"
        case .bottom: "下方居中"
        case .bottomRight: "右下角"
        }
    }

    /// AppKit coordinates, shared by the ring glyphs and output frames.
    var direction: CGVector {
        switch self {
        case .topLeft: CGVector(dx: -1, dy: 1)
        case .top: CGVector(dx: 0, dy: 1)
        case .topRight: CGVector(dx: 1, dy: 1)
        case .left: CGVector(dx: -1, dy: 0)
        case .center, .maximize: .zero
        case .right: CGVector(dx: 1, dy: 0)
        case .bottomLeft: CGVector(dx: -1, dy: -1)
        case .bottom: CGVector(dx: 0, dy: -1)
        case .bottomRight: CGVector(dx: 1, dy: -1)
        }
    }

    /// Round only the dividing line so adjoining halves tile even odd-sized screens.
    func frame(in available: CGRect, cycle: Int = 0, windowSize: CGSize? = nil) -> CGRect {
        if self == .center {
            // The miniature uses a symbolic inset. Actual placement keeps the
            // captured size unless a dimension exceeds the destination display.
            guard let windowSize else {
                return available.insetBy(dx: available.width / 5, dy: available.height / 5)
            }
            let width = min(available.width, windowSize.width)
            let height = min(available.height, windowSize.height)
            return CGRect(x: available.minX + ((available.width - width) / 2).rounded(.down),
                          y: available.minY + ((available.height - height) / 2).rounded(.down),
                          width: width, height: height)
        }
        let direction = self.direction
        let ratio: (part: CGFloat, total: CGFloat)
        switch supportsCycle ? max(0, cycle) % 3 : 0 {
        case 1: ratio = (1, 3)
        case 2: ratio = (2, 3)
        default: ratio = (1, 2)
        }
        let splitY = available.minY + (available.height / 2).rounded(.down)
        let minY = direction.dy > 0 ? splitY : available.minY
        let maxY = direction.dy < 0 ? splitY : available.maxY
        if self == .top || self == .bottom {
            let width = (available.width * ratio.part / ratio.total).rounded(.down)
            let x = available.minX + ((available.width - width) / 2).rounded(.down)
            return CGRect(x: x, y: minY, width: width, height: maxY - minY)
        }
        let xParts = direction.dx > 0 ? ratio.total - ratio.part : ratio.part
        let splitX = available.minX + (available.width * xParts / ratio.total).rounded(.down)
        let minX = direction.dx > 0 ? splitX : available.minX
        let maxX = direction.dx < 0 ? splitX : available.maxX
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

enum WindowPlacementLayout {
    static let hubRadius: CGFloat = 51
    static let ringRadius: CGFloat = 73
    private static let sectors: [WindowPlacementZone] = [
        .right, .topRight, .top, .topLeft, .left, .bottomLeft, .bottom, .bottomRight
    ]

    /// The menu is centered on the physical display, including the menu bar and Dock.
    static func zone(at pointer: CGPoint, in screenFrame: CGRect,
                     previous: WindowPlacementZone? = nil) -> WindowPlacementZone? {
        guard screenFrame.width.isFinite, screenFrame.height.isFinite,
              screenFrame.width > 0, screenFrame.height > 0,
              pointer.x >= screenFrame.minX, pointer.x <= screenFrame.maxX,
              pointer.y >= screenFrame.minY, pointer.y <= screenFrame.maxY else { return nil }
        let dx = pointer.x - screenFrame.midX
        let dy = pointer.y - screenFrame.midY
        let shortRadius = min(screenFrame.width, screenFrame.height) / 2
        let ring = min(ringRadius, shortRadius / 2)
        let hub = ring * hubRadius / ringRadius
        let radialSlop = min(4, hub * 0.1)
        let threshold = switch previous {
        case nil: hub
        case .center, .maximize: hub + radialSlop
        default: hub - radialSlop
        }
        if hypot(dx, dy) <= threshold { return .center }

        // Keep the circular controls under the cursor. Beyond the rim, scale each
        // axis toward a square so that even an ultrawide display has four usable corners.
        func scaled(_ delta: CGFloat, halfExtent: CGFloat) -> CGFloat {
            let distance = abs(delta)
            guard distance > ring else { return delta }
            let length = ring + (distance - ring) * (shortRadius - ring) / (halfExtent - ring)
            return delta < 0 ? -length : length
        }
        let x = scaled(dx, halfExtent: screenFrame.width / 2)
        let y = scaled(dy, halfExtent: screenFrame.height / 2)
        let octant = atan2(y, x) / (.pi / 4)
        guard octant.isFinite else { return nil }
        let position = octant < 0 ? octant + 8 : octant
        if let previous, let index = sectors.firstIndex(of: previous) {
            let difference = abs(position - CGFloat(index))
            // Keep the previous sector for an additional three degrees across its seam.
            if min(difference, 8 - difference) <= 0.5 + 3.0 / 45 { return previous }
        }
        return sectors[Int(position.rounded()) % sectors.count]
    }
}
