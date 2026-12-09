import AppKit

@MainActor
enum WindowPlacementInteractionTests {
    /// A focus change swaps the resolver's answer without changing an already-bound target.
    private final class Window: WindowPlacementWindow {
        let title = "测试窗口"
        var origin = CGPoint(x: 16, y: 500)
        var dimensions = CGSize(width: 420, height: 280)
        var writes = 0
        var frame: CGRect {
            CGRect(x: origin.x, y: origin.y - dimensions.height, width: dimensions.width, height: dimensions.height)
        }

        func ensureResizable() throws {}
        func ensureMovable() throws {}
        func size() -> CGSize { dimensions }
        func topLeft() -> CGPoint { origin }
        func setTopLeft(_ point: CGPoint) {
            origin = point
            writes += 1
        }
        func setSize(_ size: CGSize) {
            dimensions = size
            writes += 1
        }
    }

    private final class Access: WindowResizeAccess {
        var isTrusted = true
        var focus = Window()
        var lookups = 0
        func focusedWindow(pid: pid_t) -> any WindowResizeWindow {
            lookups += 1
            return focus
        }
    }

    private final class Surface: WindowPlacementSurface {
        var pointer: WindowPlacementPointer?
        var lastChoice: WindowPlacementChoice?
        var event: ((WindowPlacementInputEvent) -> Void)?
        var starts = 0
        var stops = 0

        func sample() -> WindowPlacementPointer? { pointer }
        func start(_ event: @escaping (WindowPlacementInputEvent) -> Void) {
            self.event = event
            starts += 1
        }
        func preview(_ choice: WindowPlacementChoice) { lastChoice = choice }
        func stop() {
            event = nil
            stops += 1
        }
    }

    static func run(_ check: (String, Bool) -> Void) async {
        let pid: pid_t = 789011
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let visible = CGRect(x: 0, y: 40, width: 1200, height: 830)
        let second = CGRect(x: -1200, y: 0, width: 1200, height: 900)
        let secondVisible = CGRect(x: -1160, y: 0, width: 1160, height: 875)
        let surface = Surface()
        let access = Access()
        var errors: [Error] = []
        let controller = WindowPlacementController(service: WindowResizeService(access: access),
                                                   surface: surface, report: { errors.append($0) })

        func aim(_ x: CGFloat, _ y: CGFloat, display: CGRect = screen, workArea: CGRect = visible) {
            surface.pointer = WindowPlacementPointer(location: CGPoint(x: x, y: y),
                                                     screenFrame: display, visibleFrame: workArea)
        }
        func waitFor(_ predicate: () -> Bool) async {
            let deadline = ContinuousClock.now + .seconds(1)
            while !predicate() && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        }

        let bound = access.focus
        aim(90, 450)
        controller.begin(for: pid, mode: .held)
        check("placement gesture: press previews the pointer's existing zone immediately",
              surface.starts == 1 && surface.lastChoice?.zone == .left &&
              surface.lastChoice?.frame == CGRect(x: 0, y: 40, width: 600, height: 830) && bound.writes == 0)
        aim(1140, 790)
        surface.event?(.pointerMoved)
        check("placement gesture: moving updates the preview only",
              surface.lastChoice?.zone == .topRight && bound.writes == 0)
        // The release may arrive before the run loop delivered the final mouse-moved event.
        aim(80, 30)
        access.focus = Window()
        controller.releaseHotKey()
        await waitFor { bound.writes > 0 }
        check("placement gesture: release samples the final pointer and changes only the initially bound window",
              bound.frame == WindowPlacementZone.bottomLeft.frame(in: visible) && access.focus.writes == 0 &&
              access.lookups == 1 && surface.stops > 0)

        aim(75, 470)
        let next = access.focus
        controller.begin(for: pid, mode: .held)
        let staleEvent = surface.event
        controller.cancel()
        staleEvent?(.confirm)
        await Task.yield()
        check("placement gesture: cancellation ignores a delayed completion",
              next.writes == 0 && surface.event == nil)
        controller.begin(for: pid, mode: .held)
        staleEvent?(.confirm)
        staleEvent?(.cancel)
        check("placement gesture: a prior session's callbacks cannot act on a new session",
              surface.event != nil && next.writes == 0)
        surface.event?(.click)
        check("placement gesture: one held click previews one third",
              surface.lastChoice?.zone == .left && surface.lastChoice?.frame.width == 400 && next.writes == 0)
        surface.event?(.click)
        check("placement gesture: two held clicks preview two thirds", surface.lastChoice?.frame.width == 800)
        surface.event?(.click)
        check("placement gesture: a third click restores the half", surface.lastChoice?.frame.width == 600)
        surface.event?(.click)
        aim(-1140, 450, display: second, workArea: secondVisible)
        surface.event?(.pointerMoved)
        check("placement gesture: entering the same zone on another display resets its proportion",
              surface.lastChoice?.zone == .left && surface.lastChoice?.cycle == 0 &&
              surface.lastChoice?.screenFrame == second && surface.lastChoice?.frame == WindowPlacementZone.left.frame(in: secondVisible))
        controller.releaseHotKey()
        await waitFor { next.writes > 0 }
        check("placement gesture: a cross-screen release places into that display's visible frame",
              next.frame == WindowPlacementZone.left.frame(in: secondVisible))

        aim(1120, 450)
        controller.begin(for: pid, mode: .menu)
        controller.releaseHotKey()
        check("placement gesture: a key release does not confirm a menu session", surface.event != nil)
        surface.event?(.click)
        await waitFor { next.frame == WindowPlacementZone.right.frame(in: visible) }
        check("placement gesture: a menu click confirms the current zone", next.frame == WindowPlacementZone.right.frame(in: visible))
        aim(90, 450)
        controller.begin(for: pid, mode: .menu)
        aim(650, 450)
        surface.event?(.confirm)
        await waitFor { next.frame == visible }
        check("placement gesture: Return confirms a menu session using the current pointer", next.frame == visible)

        access.isTrusted = false
        let startsBefore = surface.starts
        let lookupsBefore = access.lookups
        controller.begin(for: pid, mode: .held)
        check("placement gesture: a missing grant reports permission before installing the surface",
              errors.count == 1 && errors.first as? WindowResizeError == .permissionRequired &&
              surface.starts == startsBefore && access.lookups == lookupsBefore && surface.event == nil)
    }
}
