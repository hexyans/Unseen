#if UNSEEN_SELFTEST
import AppKit
import Carbon.HIToolbox

@MainActor
enum WindowPlacementLayoutSelfTest {
    static func run(_ check: (String, Bool) -> Void) {
        let displays = [
            CGRect(x: 0, y: 0, width: 1500, height: 900),
            CGRect(x: -940, y: 120, width: 940, height: 1600),
            CGRect(x: 35, y: -870, width: 3500, height: 870)
        ]
        let compass: [WindowPlacementZone] = [
            .right, .topRight, .top, .topLeft, .left, .bottomLeft, .bottom, .bottomRight
        ]
        for (index, screen) in displays.enumerated() {
            func point(_ radius: CGFloat, _ degrees: CGFloat) -> CGPoint {
                let angle = degrees * .pi / 180
                return CGPoint(x: screen.midX + radius * cos(angle), y: screen.midY + radius * sin(angle))
            }
            check("placement: every direction has the same angle under the ring on display \(index)",
                  compass.enumerated().allSatisfy { i, zone in
                      [-21, 0, 21].allSatisfy {
                          WindowPlacementLayout.zone(at: point(62, CGFloat(i * 45 + $0)), in: screen) == zone
                      }
                  })
            check("placement: every outer edge and corner is reachable on display \(index)", compass.allSatisfy { zone in
                let edge = CGPoint(x: screen.midX + zone.direction.dx * screen.width / 2,
                                   y: screen.midY + zone.direction.dy * screen.height / 2)
                return WindowPlacementLayout.zone(at: edge, in: screen) == zone
            })
            let x = screen.midX + screen.width * 0.15
            check("placement: the upper sector narrows toward the hub on display \(index)",
                  WindowPlacementLayout.zone(at: CGPoint(x: x, y: screen.maxY), in: screen) == .top &&
                  WindowPlacementLayout.zone(at: CGPoint(x: x, y: screen.midY + screen.height * 0.265),
                                              in: screen) == .topRight)
            check("placement: a small movement across each seam keeps the last direction on display \(index)",
                  compass.enumerated().allSatisfy { i, zone in
                      let next = compass[(i + 1) % compass.count]
                      let seam = point(62, CGFloat(i * 45 + 24))
                      let across = point(62, CGFloat(i * 45 + 27))
                      return WindowPlacementLayout.zone(at: seam, in: screen) == next &&
                          WindowPlacementLayout.zone(at: seam, in: screen, previous: zone) == zone &&
                          WindowPlacementLayout.zone(at: across, in: screen, previous: zone) == next
                  })
            check("placement: the center has stable entry and exit thresholds on display \(index)",
                  WindowPlacementLayout.zone(at: point(0, 0), in: screen) == .center &&
                  WindowPlacementLayout.zone(at: point(53, 0), in: screen, previous: .center) == .center &&
                  WindowPlacementLayout.zone(at: point(53, 0), in: screen, previous: .maximize) == .center &&
                  WindowPlacementLayout.zone(at: point(56, 0), in: screen, previous: .maximize) == .right &&
                  WindowPlacementLayout.zone(at: point(49, 0), in: screen, previous: .right) == .right &&
                  WindowPlacementLayout.zone(at: point(46, 0), in: screen, previous: .right) == .center)
        }
        check("placement: no destination for an empty display or a pointer outside it",
              WindowPlacementLayout.zone(at: .zero, in: .zero) == nil &&
              WindowPlacementLayout.zone(at: CGPoint(x: -1, y: 2), in: displays[0]) == nil)

        let available = CGRect(x: -1891, y: 71, width: 1765, height: 951)
        let quadrants: [WindowPlacementZone] = [.topLeft, .topRight, .bottomLeft, .bottomRight]
        let tiles = quadrants.map { $0.frame(in: available) }
        check("placement: four quarters tile the usable screen without gaps or overlap",
              tiles.allSatisfy { available.contains($0) } &&
              tiles.reduce(0) { $0 + $1.width * $1.height } == available.width * available.height &&
              tiles.indices.allSatisfy { i in tiles.dropFirst(i + 1).allSatisfy { tiles[i].intersection($0).isEmpty } })
        check("placement: maximum and side halves respect Dock and menu bar offsets",
              WindowPlacementZone.maximize.frame(in: available) == available &&
              WindowPlacementZone.right.frame(in: available) == tiles[1].union(tiles[3]) &&
              WindowPlacementZone.left.frame(in: available) == tiles[0].union(tiles[2]))
        let top = WindowPlacementZone.top.frame(in: available)
        let bottom = WindowPlacementZone.bottom.frame(in: available)
        check("placement: top and bottom are centered inside odd-sized work areas and meet at the same line",
              abs(top.midX - available.midX) <= 0.5 && top.width == tiles[0].width &&
              bottom.midX == top.midX && top.minY == bottom.maxY &&
              top.maxY == available.maxY && bottom.minY == available.minY)

        let thirds = CGRect(x: -1700, y: 80, width: 1500, height: 900)
        for zone in WindowPlacementZone.allCases {
            if zone.supportsCycle {
                let direction = zone.direction
                let spans = (0..<4).map { zone.frame(in: thirds, cycle: $0) }
                check("placement: \(zone.title) cycles half, third, two thirds and half of the width",
                      spans.map(\.width) == [750, 500, 1000, 750] &&
                      zone.title(cycle: 1).contains("1/3") && zone.title(cycle: 2).contains("2/3"))
                check("placement: \(zone.title) keeps its height throughout the cycle", spans.allSatisfy {
                    direction.dy == 0 ? $0.height == thirds.height : $0.height == thirds.height / 2 && $0.midX == thirds.midX
                })
                check("placement: \(zone.title) keeps its chosen edge for every ratio", spans.allSatisfy {
                    (direction.dx <= 0 || $0.maxX == thirds.maxX) && (direction.dx >= 0 || $0.minX == thirds.minX) &&
                    (direction.dy <= 0 || $0.maxY == thirds.maxY) && (direction.dy >= 0 || $0.minY == thirds.minY)
                })
            } else {
                check("placement: \(zone.title) keeps its geometry when cycling",
                      zone.frame(in: thirds) == zone.frame(in: thirds, cycle: 2) && zone.title == zone.title(cycle: 2))
            }
        }

        let bounds = CGRect(x: 0, y: 0, width: 420, height: 330)
        let view = WindowPlacementView(frame: bounds)
        let left = WindowPlacementZone.left.frame(in: bounds)
        view.update(zone: .left, preview: left)
        let light = bitmap(of: view, appearance: .aqua)
        let dark = bitmap(of: view, appearance: .darkAqua)
        check("placement: ring is centered and the preview only covers the destination",
              [light, dark].allSatisfy { rep in
                  guard let rep else { return false }
                  return (rep.colorAt(x: 210, y: 165)?.alphaComponent ?? 0) > 0.9 &&
                      (rep.colorAt(x: 28, y: 160)?.alphaComponent ?? 0) > 0.03 &&
                      (rep.colorAt(x: 390, y: 160)?.alphaComponent ?? 1) < 0.01
              })
        check("placement: ring leaves clear space around its miniature window",
              [light, dark].allSatisfy { ($0?.colorAt(x: 247, y: 165)?.alphaComponent ?? 1) < 0.01 })
        let trackPoint = (x: 277, y: 165)
        let lightColor = light?.colorAt(x: trackPoint.x, y: trackPoint.y)?.usingColorSpace(.sRGB)
        let darkColor = dark?.colorAt(x: trackPoint.x, y: trackPoint.y)?.usingColorSpace(.sRGB)
        check("placement: ring follows the application's light and dark appearances",
              (lightColor?.redComponent ?? 0) - (darkColor?.redComponent ?? 1) > 0.4)
        view.update(zone: .right, preview: WindowPlacementZone.right.frame(in: bounds))
        let changed = bitmap(of: view, appearance: .darkAqua)
        let selected = changed?.colorAt(x: trackPoint.x, y: trackPoint.y)?.usingColorSpace(.sRGB)
        let difference = zip([selected?.redComponent, selected?.greenComponent, selected?.blueComponent],
                             [darkColor?.redComponent, darkColor?.greenComponent, darkColor?.blueComponent])
            .map { abs(($0.0 ?? 0) - ($0.1 ?? 0)) }.max() ?? 0
        check("placement: the ring highlights the chosen direction", difference > 0.10)
        if let path = ProcessInfo.processInfo.environment["UNSEEN_TEST_OUT"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            let samples: [(String, NSAppearance.Name, WindowPlacementZone, Int)] = [
                ("placement-ring-light", .aqua, .topRight, 0),
                ("placement-ring-dark", .darkAqua, .top, 2),
                ("placement-ring-center", .aqua, .center, 0),
                ("placement-ring-maximize", .aqua, .maximize, 0)
            ]
            for (name, appearance, zone, cycle) in samples {
                let frame = zone.frame(in: bounds, cycle: cycle, windowSize: CGSize(width: 280, height: 220))
                view.update(zone: zone, preview: frame, cycle: cycle)
                let rep = bitmap(of: view, appearance: appearance, scale: 2)
                try? rep?.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(name + ".png"))
            }
        }
        check("placement: overlay drawing accepts no mouse input", view.hitTest(CGPoint(x: bounds.midX, y: bounds.midY)) == nil)
        checkAnimation(on: view, in: bounds, check)
        checkInputRouting(check)
    }

    /// Inspect the animations scheduled on detached layers without playing them on the desktop.
    private static func checkAnimation(on view: WindowPlacementView, in bounds: CGRect, _ check: (String, Bool) -> Void) {
        func tree(_ layer: CALayer) -> [CALayer] {
            [layer] + (layer.sublayers ?? []).flatMap(tree)
        }
        guard let layer = view.layer else { check("placement motion: drawing has layers", false); return }
        let layers = tree(layer)
        func rotation() -> (start: Double, end: Double)? {
            guard let spring = layers.compactMap({ $0.animation(forKey: "transform.rotation.z") as? CASpringAnimation }).first,
                  let start = spring.fromValue as? NSNumber, let end = spring.toValue as? NSNumber else { return nil }
            return (start.doubleValue, end.doubleValue)
        }
        func select(_ zone: WindowPlacementZone, animated: Bool) {
            view.update(zone: zone, preview: zone.frame(in: bounds), animated: animated)
        }

        select(.topLeft, animated: false)
        select(.bottomLeft, animated: true)
        let crossing = rotation()
        check("placement motion: crossing the angle seam takes a quarter turn",
              crossing.map { abs($0.end - $0.start - .pi / 2) < 0.001 } == true)
        select(.top, animated: true)
        let reverse = rotation()
        check("placement motion: a rapid reversal replaces the spring and ends at the new bearing",
              reverse.map { abs(cos($0.end)) < 0.001 && sin($0.end) > 0.99 && abs($0.end - $0.start) <= .pi } == true)
        select(.maximize, animated: false)
        check("placement motion: returning to center immediately clears destination and selection animations",
              layers.allSatisfy { $0.animation(forKey: "bounds") == nil && $0.animation(forKey: "position") == nil
                  && $0.animation(forKey: "transform.rotation.z") == nil })

        view.setPresented(true, animated: true, fresh: true)
        check("placement motion: opening starts small and springs to full size",
              layers.contains { layer in
                  guard let spring = layer.animation(forKey: "transform.scale") as? CASpringAnimation,
                        let scale = spring.fromValue as? NSNumber else { return false }
                  return scale.doubleValue < 0.9
              })
        view.setPresented(false, animated: true)
        view.setPresented(true, animated: true)
        let opacity = layers.compactMap { $0.animation(forKey: "opacity") as? CABasicAnimation }.first
        check("placement motion: reopening retargets the outgoing fade", (opacity?.toValue as? NSNumber)?.doubleValue == 1)
        view.setPresented(false, animated: false)
        view.setPresented(true, animated: false)
        check("placement motion: reduced-motion visibility changes leave no transition running",
              layers.allSatisfy { $0.animation(forKey: "transform.scale") == nil && $0.animation(forKey: "opacity") == nil })
    }

    /// Deliver events only to a detached panel. Nothing is posted to the event queue.
    private static func checkInputRouting(_ check: (String, Bool) -> Void) {
        let panel = WindowPlacementInputPanel(screenFrame: CGRect(x: 0, y: 0, width: 420, height: 330))
        var received: [WindowPlacementInputEvent] = []
        panel.handler = { received.append($0) }
        func key(_ code: Int, _ text: String, _ flags: NSEvent.ModifierFlags, repeatKey: Bool = false) -> Bool {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                               windowNumber: 0, context: nil, characters: text,
                                               charactersIgnoringModifiers: text, isARepeat: repeatKey, keyCode: UInt16(code))
            else { return false }
            return panel.handleKey(event)
        }
        let cycled = key(kVK_Tab, "\t", [.control, .option])
        let repeatHandled = key(kVK_Tab, "\t", [.control, .option], repeatKey: true)
        let confirmed = key(kVK_Return, "\r", [.command, .shift])
        let escaped = key(kVK_Escape, "\u{1b}", [.option])
        check("placement input: modified Tab, Return and Escape route while holding the shortcut",
              cycled && repeatHandled && confirmed && escaped && received == [.cycle, .confirm, .cancel])
        received.removeAll()
        let closed = key(kVK_ANSI_W, "w", [.command])
        let systemCancel = key(kVK_ANSI_Period, ".", [.command])
        let unrelated = key(kVK_ANSI_K, "k", [.command])
        check("placement input: standard close and cancel commands work, unrelated commands pass through",
              closed && systemCancel && !unrelated && received == [.cancel, .cancel])
        received.removeAll()
        func mouse(_ type: NSEvent.EventType) {
            if let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: 10, y: 10), modifierFlags: [],
                                              timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
                                              clickCount: 1, pressure: 1) { panel.sendEvent(event) }
        }
        mouse(.mouseMoved)
        mouse(.leftMouseDragged)
        check("placement input: moving and dragging both refresh the preview", received == [.pointerMoved, .pointerMoved])
        received.removeAll()
        mouse(.leftMouseUp)
        check("placement input: releasing the status menu click does not confirm", received.isEmpty)
        mouse(.leftMouseDown)
        mouse(.leftMouseUp)
        mouse(.rightMouseDown)
        mouse(.rightMouseUp)
        check("placement input: a complete left click selects and right click cancels", received == [.click, .cancel])
        check("placement input: capture panel borrows keyboard focus without app activation",
              panel.styleMask.contains(.nonactivatingPanel) && panel.canBecomeKey && !panel.canBecomeMain && !panel.isVisible)
    }

    /// Draw directly into a bitmap. No panel is created or ordered on screen.
    private static func bitmap(of view: WindowPlacementView, appearance: NSAppearance.Name, scale: CGFloat = 1) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale),
                                         pixelsHigh: Int(view.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        view.appearance = NSAppearance(named: appearance)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: scale, y: scale)
        context.cgContext.clear(view.bounds)
        view.layoutSubtreeIfNeeded()
        view.layer?.render(in: context.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}
#endif
