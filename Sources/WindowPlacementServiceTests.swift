#if UNSEEN_SELFTEST
import AppKit

@MainActor
enum WindowPlacementServiceTests {
    private final class Window: WindowPlacementWindow {
        let title = "放置测试"
        var origin = CGPoint(x: 40, y: 850)
        var dimensions = CGSize(width: 800, height: 600)
        var minimum = CGSize.zero
        var rowHeight: CGFloat?
        var failNextResize = false
        var movable = true
        var operations: [String] = []

        func ensureResizable() throws {}
        func ensureMovable() throws {
            if !movable { throw WindowResizeError.notMovable }
        }
        func size() -> CGSize { dimensions }
        func topLeft() -> CGPoint { origin }
        func setTopLeft(_ point: CGPoint) {
            operations.append("move")
            origin = point
        }
        func setSize(_ size: CGSize) throws {
            operations.append("resize")
            if failNextResize {
                failNextResize = false
                throw WindowResizeError.rejected
            }
            dimensions = CGSize(width: max(minimum.width, size.width), height: max(minimum.height, size.height))
            if let rowHeight { dimensions.height = (dimensions.height / rowHeight).rounded(.down) * rowHeight }
        }
    }

    private final class Access: WindowResizeAccess {
        var isTrusted = true
        var focused = Window()
        var lookups = 0

        func focusedWindow(pid: pid_t) throws -> any WindowResizeWindow {
            lookups += 1
            return focused
        }
    }

    static func run(_ check: (String, Bool) -> Void) async {
        let coordinates: [(CGPoint, CGPoint)] = [
            (.init(x: 0, y: 900), .zero),
            (.init(x: -1600, y: 1100), .init(x: -1600, y: -200)),
            (.init(x: 1920, y: -210), .init(x: 1920, y: 1110)),
            (.init(x: -156.5, y: 725.5), .init(x: -156.5, y: 174.5))
        ]
        for (cocoa, ax) in coordinates {
            check("placement: absolute point round-trips across display origins and scales \(cocoa)",
                  DisplayCoordinates.flip(cocoa, primaryMaxY: 900) == ax &&
                  DisplayCoordinates.flip(ax, primaryMaxY: 900) == cocoa)
        }

        let access = Access()
        let service = WindowResizeService(access: access)
        let selected = access.focused
        let destination = CGRect(x: -1300, y: 950, width: 640.5, height: 420.5)
        do {
            let target = try service.resolve(pid: 712345)
            access.focused = Window()
            let actual = try await service.place(target, in: destination)
            check("placement: moves the originally selected window to another display in logical points",
                  actual == destination && selected.operations == ["move", "resize"] &&
                  access.lookups == 1 && access.focused.operations.isEmpty)
            let count = selected.operations.count
            _ = try await service.place(target, in: destination)
            check("placement: an already placed window needs no further writes", selected.operations.count == count)

            selected.minimum = .init(width: 550, height: 420)
            let small = CGRect(x: 1920, y: -200, width: 300, height: 200)
            let limited = try await service.place(target, in: small)
            check("placement: reads the constrained frame with its requested upper-left corner",
                  limited == CGRect(x: small.minX, y: small.maxY - 420, width: 550, height: 420))

            selected.failNextResize = true
            do {
                _ = try await service.place(target, in: destination)
                check("placement: a failed resize reports the failure", false)
            } catch {
                let restored = try selected.placementFrame()
                check("placement: a failed resize after moving restores the original frame",
                      error as? WindowResizeError == .rejected && restored == limited)
            }
            let writes = selected.operations.count
            selected.movable = false
            do {
                _ = try await service.place(target, in: destination)
                check("placement: refuses an immovable window", false)
            } catch {
                check("placement: an immovable window stays untouched",
                      error as? WindowResizeError == .notMovable && selected.operations.count == writes)
            }
            selected.movable = true
            access.isTrusted = false
            do {
                _ = try await service.place(target, in: destination)
                check("placement: refuses a revoked accessibility grant", false)
            } catch {
                check("placement: revoked access cannot move another application",
                      error as? WindowResizeError == .permissionRequired && selected.operations.count == writes)
            }
        } catch {
            check("placement: mock window operations complete (\(error))", false)
        }

        await checkEdgeAlignment(check)

        let hidden = NSWindow(contentRect: NSRect(x: 80, y: 60, width: 500, height: 400),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        let native = LocalResizeWindow(window: hidden)
        let point = CGPoint(x: 160, y: 510)
        native.setTopLeft(point)
        do {
            try native.setSize(CGSize(width: 400, height: 300))
            check("placement: a hidden AppKit window moves then resizes around its top-left",
                  !hidden.isVisible && native.topLeft() == point &&
                  hidden.frame == CGRect(x: 160, y: 210, width: 400, height: 300))
        } catch {
            check("placement: a hidden window responds to AppKit sizing (\(error))", false)
        }
    }

    private static func checkEdgeAlignment(_ check: (String, Bool) -> Void) async {
        let access = Access()
        let selected = access.focused
        let service = WindowResizeService(access: access)
        let visible = CGRect(x: -1450, y: 40, width: 1440, height: 950)
        do {
            let target = try service.resolve(pid: 712345)
            let right = WindowPlacementZone.right.frame(in: visible, cycle: 1)
            selected.minimum.width = 520
            let fitted = try await service.place(target, in: right, zone: .right, visibleFrame: visible)
            check("placement: a minimum-width window still meets the right edge of its display",
                  right.width == 480 && fitted.width == 520 && fitted.maxX == visible.maxX &&
                  fitted.maxY == visible.maxY)

            selected.rowHeight = 20
            let bottom = WindowPlacementZone.bottomRight.frame(in: visible)
            let gridded = try await service.place(target, in: bottom, zone: .bottomRight, visibleFrame: visible)
            check("placement: a window snapping down to whole rows stays flush with the bottom-right corner",
                  gridded.height == 460 && gridded.minY == visible.minY && gridded.maxX == visible.maxX)

            let hub = WindowPlacementZone.center.frame(in: visible, windowSize: CGSize(width: 480, height: 415))
            let adjusted = try await service.place(target, in: hub, zone: .center, visibleFrame: visible)
            check("placement: the hub centers both axes after minimum width and row constraints",
                  adjusted.width == 520 && adjusted.height == 400 &&
                  adjusted.midX == visible.midX && adjusted.midY == visible.midY)

            selected.rowHeight = nil
            let top = WindowPlacementZone.top.frame(in: visible, cycle: 1)
            let centered = try await service.place(target, in: top, zone: .top, visibleFrame: visible)
            check("placement: a minimum-width top window stays centered on the working area",
                  top.width == 480 && centered.width == 520 && centered.midX == visible.midX &&
                  centered.maxY == visible.maxY)
            selected.minimum = CGSize(width: 1510, height: 1000)
            let oversize = try await service.place(target, in: bottom, zone: .bottomRight, visibleFrame: visible)
            check("placement: an oversized minimum keeps the title bar and left edge on the selected screen",
                  oversize.size == selected.minimum && oversize.minX == visible.minX && oversize.maxY == visible.maxY)

            // Here the minimum equals the preexisting size, as it can when AX
            // hasn't reported its resize yet. A drag during readback must win.
            let userPosition = CGPoint(x: 350, y: 740)
            let movement = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(15))
                selected.origin = userPosition
            }
            let dragged = try await service.place(target, in: right, zone: .right, visibleFrame: visible)
            await movement.value
            check("placement: bounded readback does not undo a subsequent user drag",
                  dragged.minX == userPosition.x && dragged.maxY == userPosition.y && selected.origin == userPosition)
        } catch {
            check("placement: edge-aligned constrained windows complete (\(error))", false)
        }
    }
}
#endif
