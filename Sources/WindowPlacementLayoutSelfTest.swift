import AppKit
import Carbon.HIToolbox

@MainActor
enum WindowPlacementLayoutSelfTest {
    static func run(_ check: (String, Bool) -> Void) {
        let displays = [
            CGRect(x: 0, y: 0, width: 1500, height: 900),
            CGRect(x: -940, y: 120, width: 940, height: 1600),
            CGRect(x: 35, y: -870, width: 2100, height: 870)
        ]
        let grid: [[WindowPlacementZone]] = [
            [.bottomLeft, .bottom, .bottomRight], [.left, .maximize, .right], [.topLeft, .top, .topRight]
        ]
        for (index, screen) in displays.enumerated() {
            let mapped = grid.enumerated().allSatisfy { row, zones in
                zones.enumerated().allSatisfy { column, expected in
                    let point = CGPoint(x: screen.minX + (CGFloat(column) + 0.5) * screen.width / 3,
                                        y: screen.minY + (CGFloat(row) + 0.5) * screen.height / 3)
                    return WindowPlacementLayout.zone(at: point, in: screen) == expected
                }
            }
            check("placement: maps absolute pointer positions across display \(index)", mapped)
            check("placement: all exterior edges of display \(index) are reachable",
                  WindowPlacementLayout.zone(at: CGPoint(x: screen.maxX, y: screen.maxY), in: screen) == .topRight &&
                  WindowPlacementLayout.zone(at: CGPoint(x: screen.minX, y: screen.minY), in: screen) == .bottomLeft)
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
        check("placement: maximum and halves respect Dock and menu bar offsets",
              WindowPlacementZone.maximize.frame(in: available) == available &&
              WindowPlacementZone.right.frame(in: available) == tiles[1].union(tiles[3]) &&
              WindowPlacementZone.top.frame(in: available) == tiles[0].union(tiles[1]))

        let thirds = CGRect(x: -1700, y: 80, width: 1500, height: 900)
        for zone in WindowPlacementZone.allCases {
            if zone.supportsCycle {
                let direction = zone.direction
                let spans = (0..<4).map { zone.frame(in: thirds, cycle: $0) }
                let lengths = spans.map { direction.dx == 0 ? $0.height : $0.width }
                let total = direction.dx == 0 ? thirds.height : thirds.width
                check("placement: \(zone.title) cycles half, third, two thirds and half",
                      lengths == [total / 2, total / 3, total * 2 / 3, total / 2] &&
                      zone.title(cycle: 1).hasSuffix("1/3") && zone.title(cycle: 2).hasSuffix("2/3"))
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
        let hubPoint = (x: 235, y: 165)
        let lightColor = light?.colorAt(x: hubPoint.x, y: hubPoint.y)?.usingColorSpace(.sRGB)
        let darkColor = dark?.colorAt(x: hubPoint.x, y: hubPoint.y)?.usingColorSpace(.sRGB)
        check("placement: ring follows the application's light and dark appearances",
              (lightColor?.redComponent ?? 0) - (darkColor?.redComponent ?? 1) > 0.4)
        view.update(zone: .right, preview: WindowPlacementZone.right.frame(in: bounds))
        let changed = bitmap(of: view, appearance: .darkAqua)
        let first = dark?.colorAt(x: 277, y: 165)?.usingColorSpace(.sRGB)
        let second = changed?.colorAt(x: 277, y: 165)?.usingColorSpace(.sRGB)
        check("placement: the ring highlights the chosen direction", (second?.redComponent ?? 0) - (first?.redComponent ?? 1) > 0.10)
        check("placement: overlay drawing accepts no mouse input", view.hitTest(CGPoint(x: bounds.midX, y: bounds.midY)) == nil)
        checkInputRouting(check)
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
    private static func bitmap(of view: WindowPlacementView, appearance: NSAppearance.Name) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width),
                                         pixelsHigh: Int(view.bounds.height), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        view.appearance = NSAppearance(named: appearance)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.clear(view.bounds)
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}
