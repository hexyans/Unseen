import CoreGraphics

enum WindowPlacementZone: CaseIterable {
    case topLeft, top, topRight
    case left, maximize, right
    case bottomLeft, bottom, bottomRight

    var supportsCycle: Bool {
        switch self {
        case .top, .bottom, .left, .right: true
        default: false
        }
    }

    func title(cycle: Int) -> String {
        guard supportsCycle else { return title }
        switch max(0, cycle) % 3 {
        case 1: return "\(title.prefix(1)) 1/3"
        case 2: return "\(title.prefix(1)) 2/3"
        default: return title
        }
    }

    var title: String {
        switch self {
        case .topLeft: "左上角"
        case .top: "上半屏"
        case .topRight: "右上角"
        case .left: "左半屏"
        case .maximize: "最大化"
        case .right: "右半屏"
        case .bottomLeft: "左下角"
        case .bottom: "下半屏"
        case .bottomRight: "右下角"
        }
    }

    /// AppKit coordinates. The same directions drive the grid, ring glyphs and output frames.
    var direction: CGVector {
        switch self {
        case .topLeft: CGVector(dx: -1, dy: 1)
        case .top: CGVector(dx: 0, dy: 1)
        case .topRight: CGVector(dx: 1, dy: 1)
        case .left: CGVector(dx: -1, dy: 0)
        case .maximize: .zero
        case .right: CGVector(dx: 1, dy: 0)
        case .bottomLeft: CGVector(dx: -1, dy: -1)
        case .bottom: CGVector(dx: 0, dy: -1)
        case .bottomRight: CGVector(dx: 1, dy: -1)
        }
    }

    /// Round only the dividing line so adjoining halves tile even odd-sized screens.
    func frame(in available: CGRect, cycle: Int = 0) -> CGRect {
        let direction = self.direction
        let ratio: (part: CGFloat, total: CGFloat)
        switch supportsCycle ? max(0, cycle) % 3 : 0 {
        case 1: ratio = (1, 3)
        case 2: ratio = (2, 3)
        default: ratio = (1, 2)
        }
        let xParts = direction.dx > 0 ? ratio.total - ratio.part : ratio.part
        let yParts = direction.dy > 0 ? ratio.total - ratio.part : ratio.part
        let splitX = available.minX + (available.width * xParts / ratio.total).rounded(.down)
        let splitY = available.minY + (available.height * yParts / ratio.total).rounded(.down)
        let minX = direction.dx > 0 ? splitX : available.minX
        let maxX = direction.dx < 0 ? splitX : available.maxX
        let minY = direction.dy > 0 ? splitY : available.minY
        let maxY = direction.dy < 0 ? splitY : available.maxY
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

enum WindowPlacementLayout {
    /// The thirds belong to the entire display, including menu bar and Dock.
    static func zone(at pointer: CGPoint, in screenFrame: CGRect) -> WindowPlacementZone? {
        guard screenFrame.width > 0, screenFrame.height > 0,
              pointer.x >= screenFrame.minX, pointer.x <= screenFrame.maxX,
              pointer.y >= screenFrame.minY, pointer.y <= screenFrame.maxY else { return nil }
        func direction(_ fraction: CGFloat) -> CGFloat {
            if fraction < 1.0 / 3 { return -1 }
            if fraction >= 2.0 / 3 { return 1 }
            return 0
        }
        let x = direction((pointer.x - screenFrame.minX) / screenFrame.width)
        let y = direction((pointer.y - screenFrame.minY) / screenFrame.height)
        return WindowPlacementZone.allCases.first { $0.direction == CGVector(dx: x, dy: y) }
    }
}
