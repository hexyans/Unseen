import Foundation
import Testing
@testable import Unseen

@MainActor
struct InstantWindowEdgeTests {
    private let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
    private let above = CGRect(x: 0, y: 900, width: 1440, height: 800)

    private func window(_ id: Int, _ bounds: CGRect, layer: Int = 0, owner: String = "Editor") -> WindowCandidate {
        WindowCandidate(windowNumber: id, bounds: bounds, layer: layer, ownerPID: 23,
                        ownerName: owner, isOwnedBySelf: false)
    }

    private func pick(_ point: CGPoint, _ candidates: [WindowCandidate],
                      probe: (WindowCandidate) -> WindowContentProbe = { _ in .unavailable }) -> WindowPickOutcome {
        let stack = ScreenCapture.instantWindowStack(at: point, candidates: candidates,
                                                     screens: [primary, left, above], ownPID: 7)
        return stack.pick(ownCapturableWindowNumbers: [], probe: probe)
    }

    @Test func topEdgePicksTheCompositedMenuBar() throws {
        let bar = CGRect(x: left.minX, y: left.maxY - 25, width: left.width, height: 25)
        let candidates = [window(1, left, owner: "HazeOver"), window(2, bar, layer: 24, owner: "Window Server")]
        let outcome = pick(CGPoint(x: -500, y: left.maxY), candidates)
        #expect(outcome.rows.first?.reject == .helperOverlay)
        let target = try #require(outcome.pick)
        #expect(target.rect == bar)
        #expect(target.isolatedWindowID == nil)
    }

    @Test func outerEdgesAndCornersOnlyMoveTheHitPointInsideTheDisplay() {
        let candidates = [window(1, primary), window(2, left), window(3, above)]
        for point in [CGPoint(x: above.maxX, y: 1200), CGPoint(x: above.maxX, y: above.maxY)] {
            #expect(pick(point, candidates).pick?.rect == above)
        }
        #expect(pick(CGPoint(x: left.minX, y: left.minY), candidates).pick?.rect == left)
        #expect(pick(CGPoint(x: -500, y: left.maxY.nextUp), candidates).pick == nil)
        #expect(pick(CGPoint(x: above.maxX.nextUp, y: 1200), candidates).pick == nil)
    }

    @Test func edgeSamplingMovesOnlyTheOuterCoordinateAndRespectsWindowOwnership() {
        let point = CGPoint(x: left.minX + 10, y: left.maxY)
        let stack = ScreenCapture.instantWindowStack(at: point, candidates: [window(1, left)],
                                                     screens: [primary, left], ownPID: 23)
        #expect(stack.hitPoint == CGPoint(x: point.x, y: point.y.nextDown))
        let rejected = stack.pick(ownCapturableWindowNumbers: [], probe: { _ in .unavailable })
        #expect(rejected.pick == nil)
        #expect(rejected.rows.first?.reject == .ownWindow)
        let allowed = stack.pick(ownCapturableWindowNumbers: [1], probe: { _ in .unavailable })
        #expect(allowed.pick?.rect == left)
    }

    @Test func gapsNeverSnapToTheNearestWindow() {
        let point = CGPoint(x: -500, y: left.maxY + 1)
        for frames in [[primary, left, above], []] {
            let stack = ScreenCapture.instantWindowStack(at: point, candidates: [window(1, left)],
                                                         screens: frames, ownPID: 7)
            #expect(stack.hitPoint == point)
            #expect(stack.screenHeight == (frames.first?.height ?? 0))
            let outcome = stack.pick(ownCapturableWindowNumbers: [], probe: { _ in .unavailable })
            #expect(outcome.pick == nil)
            #expect(outcome.rows.first?.reject == .notUnderPointer)
        }
    }

    @Test func sharedEdgesAndInternalWindowBoundariesStayHalfOpen() {
        let candidates = [window(1, left), window(2, primary), window(3, above)]
        #expect(pick(CGPoint(x: 0, y: 600), candidates).pick?.rect == primary)
        #expect(pick(CGPoint(x: 100, y: 900), candidates).pick?.rect == above)
        let low = CGRect(x: -900, y: 0, width: 200, height: 540)
        let high = low.offsetBy(dx: 0, dy: 540)
        let pair = [window(4, low), window(5, high)]
        #expect(pick(CGPoint(x: -850, y: 540), pair).pick?.rect == high)
        #expect(pick(CGPoint(x: -700, y: left.maxY), pair).pick == nil)
        // At the very end of a display seam, only the outer coordinate moves inward.
        let corner = CGPoint(x: primary.maxX, y: primary.maxY)
        for neighbor in [primary.offsetBy(dx: primary.width, dy: 0), primary.offsetBy(dx: 0, dy: primary.height)] {
            let stack = ScreenCapture.instantWindowStack(at: corner, candidates: [window(1, primary), window(2, neighbor)],
                                                         screens: [primary, neighbor], ownPID: 7)
            let outcome = stack.pick(ownCapturableWindowNumbers: [], probe: { _ in .unavailable })
            #expect(outcome.pick?.rect == neighbor)
        }
    }

    @Test func exposedZeroCoordinateEdgesRemainOnTheNegativeDisplay() {
        let below = CGRect(x: -1920, y: -800, width: 1920, height: 800)
        for point in [CGPoint(x: 0, y: -100), CGPoint(x: -500, y: 0)] {
            let stack = ScreenCapture.instantWindowStack(at: point, candidates: [window(1, below)],
                                                         screens: [primary, below], ownPID: 7)
            let outcome = stack.pick(ownCapturableWindowNumbers: [], probe: { _ in .unavailable })
            #expect(outcome.pick?.rect == below)
            #expect(below.contains(stack.hitPoint))
        }
    }

    @Test func probeMustStillFindContentUnderThePointer() {
        let top = CGPoint(x: -500, y: left.maxY)
        let panel = window(1, left, layer: 3)
        let clipped = CGRect(x: -600, y: left.maxY - 80, width: 200, height: 80)
        let hit = pick(top, [panel]) { _ in .content(clipped) }
        #expect(hit.pick?.rect == clipped)
        #expect(hit.pick?.trimmed == true)
        let miss = pick(top, [panel]) { _ in .content(clipped.offsetBy(dx: 0, dy: -1)) }
        #expect(miss.pick == nil)
        #expect(miss.rows.first?.reject == .contentElsewhere)
    }
}
