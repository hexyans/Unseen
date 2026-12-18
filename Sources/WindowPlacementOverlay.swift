import AppKit
import QuartzCore

@MainActor
final class WindowPlacementOverlay {
    private var panel: NSPanel?
    private var dismissal: Task<Void, Never>?
    private let drawing = WindowPlacementView(frame: .zero)

    func show(_ choice: WindowPlacementChoice) {
        let screenFrame = choice.screenFrame
        guard !screenFrame.isEmpty, !choice.visibleFrame.isEmpty else { hide(); return }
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
        let opening = !window.isVisible || dismissal != nil
        let moved = window.frame != screenFrame
        dismissal?.cancel()
        dismissal = nil
        if moved { window.setFrame(screenFrame, display: false) }
        if window.appearance?.name != AppearanceRuntime.overrideAppearance?.name {
            window.appearance = AppearanceRuntime.overrideAppearance
        }
        let preview = choice.frame.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        drawing.update(zone: choice.zone, preview: preview, cycle: choice.cycle, animated: motion && !opening && !moved)
        if opening {
            drawing.setPresented(true, animated: motion, fresh: !window.isVisible)
            if !window.isVisible { window.orderFrontRegardless() }
        }
    }

    func hide() {
        guard let panel, panel.isVisible, dismissal == nil else { return }
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        drawing.setPresented(false, animated: animated)
        guard animated else { panel.orderOut(nil); return }
        dismissal = Task { [weak self, weak panel] in
            do { try await Task.sleep(for: .milliseconds(110)) } catch { return }
            guard !Task.isCancelled else { return }
            panel?.orderOut(nil)
            self?.dismissal = nil
        }
    }
}

private final class WindowPlacementPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// The ring stays fixed in the full panel. Only the outlined destination uses the usable display frame.
final class WindowPlacementView: NSView {
    private let scene = CALayer()
    private let destination = CALayer()
    private let wheel = CALayer()
    private let track = CAShapeLayer()
    private let divisions = CAShapeLayer()
    private let sector = CAShapeLayer()
    private let bearings = CAShapeLayer()
    private let miniature = CALayer()
    private let miniatureFill = CALayer()
    private let caption = CALayer()
    private let label = CATextLayer()
    private let center = CGPoint(x: 100, y: 110)
    private var selected: WindowPlacementZone = .maximize
    private var selectedCycle = 0
    private var hasSelection = false

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(scene)
        scene.addSublayer(destination)
        scene.addSublayer(wheel)
        wheel.bounds = CGRect(x: 0, y: 0, width: 200, height: 220)
        for shape in [track, divisions, sector, bearings] {
            shape.frame = wheel.bounds
            shape.fillColor = nil
            wheel.addSublayer(shape)
        }
        let radius = (WindowPlacementLayout.hubRadius + WindowPlacementLayout.ringRadius) / 2
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        track.path = CGPath(ellipseIn: circle, transform: nil)
        track.lineWidth = WindowPlacementLayout.ringRadius - WindowPlacementLayout.hubRadius
        track.shadowOpacity = 0.30
        track.shadowOffset = CGSize(width: 0, height: -2)
        track.shadowRadius = 4
        track.shadowPath = track.path?.copy(strokingWithWidth: track.lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 0)

        let ticks = CGMutablePath()
        let seams = CGMutablePath()
        for index in 0..<8 {
            let angle = CGFloat(index) * .pi / 4
            func point(_ distance: CGFloat, at angle: CGFloat) -> CGPoint {
                CGPoint(x: center.x + distance * cos(angle), y: center.y + distance * sin(angle))
            }
            ticks.move(to: point(radius - 2, at: angle))
            ticks.addLine(to: point(radius + 2, at: angle))
            seams.move(to: point(radius - 7, at: angle + .pi / 8))
            seams.addLine(to: point(radius + 7, at: angle + .pi / 8))
        }
        divisions.path = seams
        divisions.lineWidth = 0.8
        bearings.path = ticks
        bearings.lineWidth = 2.25
        bearings.lineCap = .round
        let arc = CGMutablePath()
        arc.addArc(center: center, radius: radius, startAngle: -.pi / 12, endAngle: .pi / 12, clockwise: false)
        sector.path = arc
        sector.lineWidth = 14
        sector.lineCap = .round
        sector.opacity = 0

        destination.cornerRadius = 12
        destination.cornerCurve = .continuous
        destination.borderWidth = 1.5
        miniature.frame = CGRect(x: center.x - 21, y: center.y - 14.5, width: 42, height: 29)
        miniature.cornerRadius = 6
        miniature.cornerCurve = .continuous
        miniature.borderWidth = 1
        miniature.shadowOpacity = 0.25
        miniature.shadowRadius = 3
        miniature.shadowOffset = CGSize(width: 0, height: -1)
        miniatureFill.cornerRadius = 2.5
        miniatureFill.cornerCurve = .continuous
        miniature.addSublayer(miniatureFill)
        wheel.addSublayer(miniature)
        caption.cornerRadius = 11
        caption.shadowOpacity = 0.21
        caption.shadowRadius = 3
        caption.shadowOffset = CGSize(width: 0, height: -1)
        caption.borderWidth = 0.75
        wheel.addSublayer(caption)
        label.alignmentMode = .center
        caption.addSublayer(label)
        updateColors()
        positionScene()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        positionScene()
    }

    private func positionScene() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scene.frame = bounds
        wheel.position = CGPoint(x: bounds.midX - bounds.minX, y: bounds.midY - bounds.minY)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        label.contentsScale = window?.backingScaleFactor ?? 2
    }

    private func updateColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let light = LightAppearance.usesLight(effectiveAppearance)
        let ink: NSColor = light ? .black : .white
        let surface = NSColor(white: light ? 0.97 : 0.14, alpha: 0.97).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = NSColor.controlAccentColor
            destination.backgroundColor = accent.withAlphaComponent(light ? 0.10 : 0.13).cgColor
            destination.borderColor = accent.blended(withFraction: light ? 0.14 : 0.33, of: .white)?.cgColor ?? accent.cgColor
            sector.strokeColor = accent.cgColor
            miniatureFill.backgroundColor = accent.cgColor
        }
        track.strokeColor = surface
        divisions.strokeColor = ink.withAlphaComponent(0.15).cgColor
        bearings.strokeColor = ink.withAlphaComponent(0.60).cgColor
        miniature.backgroundColor = surface
        miniature.borderColor = ink.withAlphaComponent(0.45).cgColor
        caption.backgroundColor = surface
        caption.borderColor = ink.withAlphaComponent(0.17).cgColor
        updateLabel(ink: ink)
        CATransaction.commit()
    }

    private func updateLabel(ink: NSColor) {
        let title = selected == .center ? "居中 · 停留可最大化" : selected.title(cycle: selectedCycle)
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: ink.withAlphaComponent(0.90)
        ])
        let size = text.size()
        let width = ceil(size.width) + 20
        caption.frame = CGRect(x: center.x - width / 2, y: center.y - 103, width: width, height: 22)
        label.contentsScale = window?.backingScaleFactor ?? 2
        label.frame = CGRect(x: 0, y: floor((22 - ceil(size.height)) / 2), width: width, height: ceil(size.height))
        label.string = text
    }

    func update(zone: WindowPlacementZone, preview: CGRect, cycle: Int = 0, animated: Bool = false) {
        let animate = animated && hasSelection
        let wasCentral = selected.direction == .zero
        let central = zone.direction == .zero
        selected = zone
        selectedCycle = cycle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        positionScene()
        move(destination, to: preview.insetBy(dx: 4, dy: 4), animated: animate)
        let tile = zone.frame(in: miniature.bounds.insetBy(dx: 4, dy: 4), cycle: cycle)
        move(miniatureFill, to: tile, animated: animate)
        if !central {
            let inFlight = sector.animation(forKey: "transform.rotation.z") as? CABasicAnimation
            let start: CGFloat
            if inFlight != nil, let visible = sector.presentation() {
                start = atan2(visible.transform.m12, visible.transform.m11)
            } else if let pending = inFlight?.fromValue as? NSNumber {
                // Several events can arrive before the first transaction reaches the compositor.
                start = CGFloat(pending.doubleValue)
            } else {
                start = atan2(sector.transform.m12, sector.transform.m11)
            }
            let heading = atan2(zone.direction.dy, zone.direction.dx)
            let turn = atan2(sin(heading - start), cos(heading - start))
            let selectionAngle = start + turn
            sector.setValue(selectionAngle, forKeyPath: "transform.rotation.z")
            transition(sector, "transform.rotation.z", from: start, to: selectionAngle,
                       animated: animate && !wasCentral, spring: true)
        } else if !animate {
            sector.removeAnimation(forKey: "transform.rotation.z")
        }
        let opacity: Float = central ? 0 : 1
        let oldOpacity = sector.presentation()?.opacity ?? sector.opacity
        sector.opacity = opacity
        transition(sector, "opacity", from: oldOpacity, to: opacity, animated: animate && wasCentral != central)
        updateLabel(ink: LightAppearance.usesLight(effectiveAppearance) ? .black : .white)
        hasSelection = true
        CATransaction.commit()
    }

    func setPresented(_ presented: Bool, animated: Bool, fresh: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let alpha = presented ? 1.0 : 0.0
        let scale = presented ? 1.0 : 0.92
        let previousAlpha = fresh ? 0 : (scene.presentation()?.opacity ?? scene.opacity)
        let previousScale: Any = fresh ? 0.85 : ((wheel.presentation() ?? wheel).value(forKeyPath: "transform.scale") ?? 1)
        scene.opacity = Float(alpha)
        wheel.setValue(scale, forKeyPath: "transform.scale")
        transition(scene, "opacity", from: previousAlpha, to: alpha, animated: animated)
        transition(wheel, "transform.scale", from: previousScale, to: scale, animated: animated, spring: presented)
        CATransaction.commit()
    }

    private func move(_ layer: CALayer, to frame: CGRect, animated: Bool) {
        guard frame != layer.frame || !animated else { return }
        let visible = layer.presentation() ?? layer
        let bounds = visible.bounds
        let position = visible.position
        layer.frame = frame
        transition(layer, "bounds", from: bounds, to: layer.bounds, animated: animated)
        transition(layer, "position", from: position, to: layer.position, animated: animated)
    }

    /// Retarget from the compositor's current value, including when the pointer reverses mid-flight.
    private func transition(_ layer: CALayer, _ key: String, from: Any, to: Any, animated: Bool, spring: Bool = false) {
        guard animated else { layer.removeAnimation(forKey: key); return }
        let animation: CABasicAnimation
        if spring {
            let bounce = CASpringAnimation(keyPath: key)
            bounce.stiffness = 460
            bounce.damping = 33
            bounce.duration = bounce.settlingDuration
            animation = bounce
        } else {
            animation = CABasicAnimation(keyPath: key)
            animation.duration = key == "opacity" || key == "transform.scale" ? 0.10 : 0.16
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.78, 0.2, 1)
        }
        animation.fromValue = from
        animation.toValue = to
        layer.add(animation, forKey: key)
    }
}
