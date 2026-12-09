import AppKit

@MainActor
final class WindowPlacementOverlay {
    private var panel: NSPanel?
    private let drawing = WindowPlacementView(frame: .zero)

    func show(zone: WindowPlacementZone, screenFrame: CGRect, visibleFrame: CGRect, cycle: Int = 0) {
        guard !screenFrame.isEmpty, !visibleFrame.isEmpty else { hide(); return }
        let window: NSPanel
        if let panel {
            window = panel
        } else {
            window = WindowPlacementPanel(contentRect: screenFrame, styleMask: [.borderless, .nonactivatingPanel],
                                          backing: .buffered, defer: true)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.hidesOnDeactivate = false
            window.animationBehavior = .none
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.contentView = drawing
            self.panel = window
        }
        if window.frame != screenFrame { window.setFrame(screenFrame, display: false) }
        if window.appearance?.name != AppearanceRuntime.overrideAppearance?.name {
            window.appearance = AppearanceRuntime.overrideAppearance
        }
        let preview = zone.frame(in: visibleFrame, cycle: cycle).offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        drawing.update(zone: zone, preview: preview, cycle: cycle)
        if !window.isVisible { window.orderFrontRegardless() }
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

private final class WindowPlacementPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Each glyph depicts the part of a tiny window that the action will occupy.
/// Draws in unflipped AppKit coordinates, just like the actual window placement.
final class WindowPlacementView: NSView {
    private var zone: WindowPlacementZone = .maximize
    private var preview: CGRect = .zero
    private var cycle = 0
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(zone: WindowPlacementZone, preview: CGRect, cycle: Int = 0) {
        guard self.zone != zone || self.preview != preview || self.cycle != cycle else { return }
        self.zone = zone
        self.preview = preview
        self.cycle = cycle
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let light = LightAppearance.usesLight(effectiveAppearance)
        let ink: NSColor = light ? .black : .white
        let previewEdge = NSBezierPath(roundedRect: preview.insetBy(dx: 3, dy: 3), xRadius: 11, yRadius: 11)
        ink.withAlphaComponent(0.09).setFill()
        previewEdge.fill()
        // Contrasting hairlines keep the destination visible over both photographs and solid desktops.
        NSColor.black.withAlphaComponent(0.38).setStroke()
        previewEdge.lineWidth = 3
        previewEdge.stroke()
        NSColor.white.withAlphaComponent(0.82).setStroke()
        previewEdge.lineWidth = 1
        previewEdge.stroke()

        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let radius: CGFloat = 74
        let plate = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                                width: radius * 2, height: radius * 2))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowBlurRadius = 9
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.27)
        shadow.set()
        NSColor(white: light ? 0.94 : 0.17, alpha: 0.97).setFill()
        plate.fill()
        NSGraphicsContext.restoreGraphicsState()
        ink.withAlphaComponent(0.16).setStroke()
        plate.lineWidth = 1
        plate.stroke()

        for candidate in WindowPlacementZone.allCases where candidate != .maximize {
            let direction = candidate.direction
            let length = hypot(direction.dx, direction.dy)
            let location = NSPoint(x: center.x + 54 * direction.dx / length,
                                   y: center.y + 54 * direction.dy / length)
            let selected = candidate == zone
            if selected {
                let tile = NSRect(x: location.x - 16, y: location.y - 13, width: 32, height: 26)
                ink.withAlphaComponent(light ? 0.16 : 0.20).setFill()
                NSBezierPath(roundedRect: tile, xRadius: 8, yRadius: 8).fill()
            }
            drawGlyph(candidate, cycle: selected ? cycle : 0, centeredAt: location,
                      color: ink.withAlphaComponent(selected ? 0.98 : 0.55))
        }

        let hub = NSBezierPath(ovalIn: NSRect(x: center.x - 28, y: center.y - 28, width: 56, height: 56))
        ink.withAlphaComponent(zone == .maximize ? 0.16 : 0.055).setFill()
        hub.fill()
        drawGlyph(zone, cycle: cycle, centeredAt: NSPoint(x: center.x, y: center.y + 7), color: ink.withAlphaComponent(0.91))
        let text = zone.title(cycle: cycle) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: ink.withAlphaComponent(0.92)
        ]
        let textSize = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: center.x - textSize.width / 2, y: center.y - 7 - textSize.height / 2),
                  withAttributes: attributes)
    }

    private func drawGlyph(_ zone: WindowPlacementZone, cycle: Int, centeredAt point: NSPoint, color: NSColor) {
        let frame = NSRect(x: point.x - 9, y: point.y - 6, width: 18, height: 12)
        let border = NSBezierPath(roundedRect: frame, xRadius: 2.5, yRadius: 2.5)
        color.setStroke()
        border.lineWidth = 1.4
        border.stroke()
        let region = zone.frame(in: frame.insetBy(dx: 2, dy: 2), cycle: cycle)
        color.setFill()
        NSBezierPath(roundedRect: region, xRadius: 1, yRadius: 1).fill()
    }
}
