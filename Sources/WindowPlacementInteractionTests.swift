#if UNSEEN_SELFTEST
import AppKit
import Carbon.HIToolbox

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
        var keyWindow: NSWindow?
        var pointer: WindowPlacementPointer?
        var lastChoice: WindowPlacementChoice?
        var event: ((WindowPlacementInputEvent) -> Void)?
        var lastMode: WindowPlacementMode?
        var starts = 0
        var stops = 0

        func sample() -> WindowPlacementPointer? { pointer }
        func start(mode: WindowPlacementMode, _ event: @escaping (WindowPlacementInputEvent) -> Void) {
            self.event = event
            lastMode = mode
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
        var feedbackCount = 0
        let controller = WindowPlacementController(service: WindowResizeService(access: access),
                                                   surface: surface, selectionFeedback: { feedbackCount += 1 },
                                                   report: { errors.append($0) })

        func aim(_ x: CGFloat, _ y: CGFloat, display: CGRect = screen, workArea: CGRect = visible) {
            surface.pointer = WindowPlacementPointer(location: CGPoint(x: x, y: y),
                                                     screenFrame: display, visibleFrame: workArea)
        }
        func waitFor(_ predicate: () -> Bool) async {
            let deadline = ContinuousClock.now + .seconds(2)
            while !predicate() && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        }

        let bound = access.focus
        aim(90, 450)
        controller.begin(for: pid, mode: .held)
        check("placement gesture: press previews the pointer's existing zone immediately",
              surface.starts == 1 && surface.lastChoice?.zone == .left &&
              surface.lastChoice?.frame == CGRect(x: 0, y: 40, width: 600, height: 830) && bound.writes == 0)
        aim(96, 455)
        surface.event?(.pointerMoved)
        check("placement feedback: opening produces one tick and movement within a sector is quiet", feedbackCount == 1)
        // Straddle the left / upper-left seam on the ring itself.
        for degrees in [156.0, 159.0, 156.0] {
            let angle = degrees * .pi / 180
            aim(screen.midX + 62 * cos(angle), screen.midY + 62 * sin(angle))
            surface.event?(.pointerMoved)
        }
        check("placement feedback: small reversals around a seam keep the selection and haptic count stable",
              surface.lastChoice?.zone == .left && feedbackCount == 1)
        aim(1140, 790)
        surface.event?(.pointerMoved)
        check("placement gesture: moving updates the preview only",
              surface.lastChoice?.zone == .topRight && bound.writes == 0)
        check("placement feedback: entering a new sector produces one tick", feedbackCount == 2)
        // The release may arrive before the run loop delivered the final mouse-moved event.
        aim(80, 30)
        access.focus = Window()
        controller.releaseHotKey()
        await waitFor { bound.writes > 0 }
        check("placement gesture: release samples the final pointer and changes only the initially bound window",
              bound.frame == WindowPlacementZone.bottomLeft.frame(in: visible) && access.focus.writes == 0 &&
              access.lookups == 1 && surface.stops > 0)
        check("placement feedback: releasing does not double-trigger the last selection", feedbackCount == 2)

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
        let beforeCycle = feedbackCount
        surface.event?(.click)
        check("placement gesture: one held click previews one third",
              surface.lastChoice?.zone == .left && surface.lastChoice?.frame.width == 400 && next.writes == 0)
        surface.event?(.click)
        check("placement gesture: two held clicks preview two thirds", surface.lastChoice?.frame.width == 800)
        surface.event?(.click)
        check("placement gesture: a third click restores the half", surface.lastChoice?.frame.width == 600)
        check("placement feedback: each explicit proportion change ticks once", feedbackCount == beforeCycle + 3)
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
        let centered = Window()
        access.focus = centered
        aim(90, 450)
        controller.begin(for: pid, mode: .menu)
        aim(600, 450)
        surface.event?(.confirm)
        await waitFor { centered.writes > 0 }
        check("placement gesture: Return at the hub centers the original size even without a final move event",
              centered.frame == CGRect(x: 390, y: 315, width: 420, height: 280) && centered.writes == 1)

        aim(-600, 450, display: second, workArea: secondVisible)
        controller.begin(for: pid, mode: .held)
        let shortPreview = surface.lastChoice
        controller.releaseHotKey()
        await waitFor { centered.writes > 1 }
        check("placement gesture: a short hold moves without resizing on a display with a side Dock",
              shortPreview?.zone == .center && shortPreview?.frame == centered.frame &&
              centered.frame == CGRect(x: -790, y: 297, width: 420, height: 280) && centered.writes == 2)

        aim(600, 450)
        controller.begin(for: pid, mode: .controlHeld)
        let initialFeedback = feedbackCount
        check("placement gesture: the hub initially previews the captured dimensions",
              surface.lastChoice?.zone == .center &&
              surface.lastChoice?.frame == CGRect(x: 390, y: 315, width: 420, height: 280))
        await waitFor { surface.lastChoice?.zone == .maximize }
        check("placement gesture: dwelling without movement previews maximum once without applying",
              surface.lastChoice?.zone == .maximize && surface.lastChoice?.frame == visible &&
              feedbackCount == initialFeedback + 1 && centered.writes == 2)
        aim(653, 450)
        surface.event?(.pointerMoved)
        controller.releaseHotKey()
        await waitFor { centered.frame == visible }
        check("placement gesture: Control release commits the maximum preview even near the hub edge",
              centered.frame == visible && feedbackCount == initialFeedback + 1)

        aim(-600, 450, display: second, workArea: secondVisible)
        controller.begin(for: pid, mode: .menu)
        await waitFor { surface.lastChoice?.zone == .maximize }
        let menuPreview = surface.lastChoice
        surface.event?(.click)
        await waitFor { centered.frame == secondVisible }
        check("placement gesture: a menu click after dwelling commits maximum on the selected display",
              menuPreview?.zone == .maximize && menuPreview?.frame == secondVisible && centered.frame == secondVisible)

        aim(600, 450)
        controller.begin(for: pid, mode: .menu)
        let cancelledDeadline = surface.lastChoice?.maximizeAt
        let beforeCancel = centered.writes
        surface.event?(.cancel)
        aim(90, 450)
        controller.begin(for: pid, mode: .held)
        aim(600, 450)
        surface.event?(.pointerMoved)
        check("placement gesture: entering the hub after cancellation starts a fresh dwell",
              surface.lastChoice?.zone == .center && cancelledDeadline != nil &&
              surface.lastChoice?.maximizeAt != cancelledDeadline && centered.writes == beforeCancel)
        aim(1120, 450)
        // Do not deliver the final move. The dwell wake-up itself must sample it.
        await waitFor { surface.lastChoice?.zone == .right }
        check("placement gesture: a pending dwell rechecks the pointer before selecting maximum",
              surface.lastChoice?.zone == .right && centered.writes == beforeCancel)
        controller.cancel()
        access.focus = next

        // Feed the production gesture state machine directly, without installing
        // a global monitor, posting an event, or opening a desktop surface.
        let noTargetStarts = surface.starts
        controller.begin(for: nil, mode: .controlHeld)
        check("placement Control: holding over an app with no target leaves focus and alerts alone",
              surface.starts == noTargetStarts && errors.isEmpty)

        let control = HeldHotKey(registrationID: 17, onPress: {
            controller.begin(for: pid, mode: .controlHeld)
        }, onRelease: controller.releaseHotKey, onCancel: controller.cancelHotKey)
        let gesture = WindowPlacementControlHold(control)
        let startCount = surface.starts
        let writesBefore = next.writes
        func pressControl(_ code: Int = kVK_Control) {
            gesture.receive(.flagsChanged, flags: .maskControl, modifierCode: code)
        }
        func releaseControl(_ code: Int = kVK_Control) {
            gesture.receive(.flagsChanged, flags: [], modifierCode: code)
        }
        pressControl()
        releaseControl()
        gesture.beginPendingHold()
        check("placement Control: a short tap performs no action", surface.starts == startCount)
        gesture.receive(.keyDown, flags: [])
        pressControl()
        gesture.beginPendingHold()
        gesture.receive(.keyUp, flags: .maskControl)
        releaseControl()
        check("placement Control: a key held before Control cannot arm placement", surface.starts == startCount)
        pressControl()
        gesture.receive(.keyDown, flags: .maskControl)
        gesture.receive(.keyUp, flags: .maskControl)
        gesture.beginPendingHold()
        releaseControl()
        check("placement Control: a shortcut during the hold delay stays with its application", surface.starts == startCount)
        for eventType: CGEventType in [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel] {
            pressControl()
            gesture.beginPendingHold()
            gesture.receive(eventType, flags: .maskControl)
            if eventType == .keyDown { gesture.receive(.keyUp, flags: .maskControl) }
            releaseControl()
            check("placement Control: input \(eventType.rawValue) cancels the passive preview without placing",
                  surface.lastMode == .controlHeld && surface.event == nil && next.writes == writesBefore)
        }
        pressControl(kVK_RightControl)
        gesture.beginPendingHold()
        aim(95, 450)
        releaseControl(kVK_RightControl)
        await waitFor { next.writes > writesBefore }
        check("placement Control: the right Control key also commits the selected zone on release",
              next.frame == WindowPlacementZone.left.frame(in: visible))

        // Only the fake surface sees this panel as key. Never order a window
        // or register a hot key in these checks.
        let panel = CaptureOverlayPanel(contentRect: screen, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
        let region = CGRect(x: 250, y: 200, width: 600, height: 400)
        let canvas = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: false, rendersOffscreen: true)
        let recording = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: false,
                                           rendersOffscreen: true, recordingMode: true)
        func holdControl(_ code: Int = kVK_Control) {
            pressControl(code)
            gesture.beginPendingHold()
        }
        func checkCapture(_ stage: String) {
            let before = (access.lookups, surface.starts, feedbackCount)
            holdControl()
            check("placement Control: \(stage) leaves the window behind the capture panel alone",
                  (access.lookups, surface.starts, feedbackCount) == before && surface.event == nil)
            controller.cancel()
            releaseControl()
        }
        surface.keyWindow = panel
        panel.contentView = canvas
        checkCapture("selection")
        canvas.applySelectionForTesting(region)
        checkCapture("annotation")
        panel.contentView = recording
        recording.applySelectionForTesting(region)
        checkCapture("recording setup")

        for mode in [WindowPlacementMode.held, .menu] {
            let before = surface.starts
            controller.begin(for: pid, mode: mode)
            check("placement Control: explicit \(mode) is still available",
                  surface.starts == before + 1 && surface.lastMode == mode)
            controller.cancel()
        }

        recording.beginRecordingUI()
        panel.ignoresMouseEvents = true
        let beforeLive = surface.starts
        holdControl(kVK_RightControl)
        check("placement Control: click-through recording still permits placement",
              surface.starts == beforeLive + 1 && surface.lastMode == .controlHeld)
        controller.cancel()
        releaseControl(kVK_RightControl)

        // A capture can take focus after the passive preview opens. Check both
        // a pointer update and a stationary pointer with no event until key-up.
        panel.contentView = canvas
        panel.ignoresMouseEvents = false
        surface.keyWindow = nil
        aim(1120, 450)
        let priorStarts = surface.starts
        let priorWrites = next.writes
        holdControl()
        surface.keyWindow = panel
        surface.event?(.pointerMoved)
        check("placement Control: moving over a newly focused capture cancels the old preview",
              surface.starts == priorStarts + 1 && surface.event == nil)
        controller.cancel()
        releaseControl()

        surface.keyWindow = nil
        holdControl()
        surface.keyWindow = panel
        releaseControl()
        check("placement Control: capture ends an existing preview on release",
              surface.starts == priorStarts + 2 && surface.event == nil)
        // A fresh hold should immediately place a different target. Wait for
        // either write so a delayed commit to the first target cannot go unnoticed.
        let fresh = Window()
        access.focus = fresh
        surface.keyWindow = NSPanel(contentRect: screen, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        holdControl()
        releaseControl()
        await waitFor { next.writes != priorWrites || fresh.writes > 0 }
        check("placement Control: only the new target moves after capture",
              next.writes == priorWrites && fresh.frame == WindowPlacementZone.right.frame(in: visible)
                && !panel.isVisible && !panel.isKeyWindow)
        access.focus = next
        surface.keyWindow = nil
        panel.contentView = nil

        access.isTrusted = false
        let startsBefore = surface.starts
        let feedbackBefore = feedbackCount
        let lookupsBefore = access.lookups
        controller.begin(for: pid, mode: .held)
        check("placement gesture: a missing grant reports permission before installing the surface",
              errors.count == 1 && errors.first as? WindowResizeError == .permissionRequired &&
              surface.starts == startsBefore && access.lookups == lookupsBefore && surface.event == nil &&
              feedbackCount == feedbackBefore)
    }
}
#endif
