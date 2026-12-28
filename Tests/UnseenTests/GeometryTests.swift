import Foundation
import Testing
@testable import Unseen

struct GeometryTests {
    @Test func pointerDisplayIncludesOuterEdgesWithoutStealingSharedEdges() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let above = CGRect(x: 0, y: 900, width: 1440, height: 800)
        let frames = [left, primary, above]
        func screen(_ x: CGFloat, _ y: CGFloat) -> CGRect? {
            DisplayCoordinates.screen(at: CGPoint(x: x, y: y), in: frames, frame: \.self)
        }
        #expect(screen(-500, 1079) == left)
        #expect(screen(-500, 1080) == left)
        #expect(screen(1440, 1000) == above)
        #expect(screen(1440, 1700) == above)
        #expect(screen(0, 800) == primary)
        #expect(screen(100, 900) == above)
        #expect(screen(0, 900) == above)
        #expect(screen(-500, 1100) == nil)
        #expect(DisplayCoordinates.screen(at: .zero, in: [CGRect](), frame: \.self) == nil)
    }

    @MainActor
    @Test func instantWindowStackUsesTheOriginalPointerDisplay() async throws {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let suite = "UnseenTests.instant.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var pointer = CGPoint(x: -20, y: 512)
        let session = InstantCaptureSession(preferences: CapturePreferences(defaults: defaults), point: pointer)
        let candidates = ["HazeOver", "Workspace"].enumerated().map { index, owner in
            WindowCandidate(windowNumber: index + 1, bounds: left, layer: 0, ownerPID: 23,
                            ownerName: owner, isOwnedBySelf: false)
        }
        let pending = Task { @MainActor in
            ScreenCapture.instantWindowStack(at: session.point, candidates: candidates, screens: [primary, left])
        }
        pointer = CGPoint(x: 20, y: 512)
        let stack = await pending.value
        #expect(stack.screenHeight == left.height)
        let outcome = WindowPicker.pick(at: session.point, candidates: stack.candidates, ownPID: 7,
                                        screenHeight: stack.screenHeight)
        #expect(outcome.pick?.candidate.windowNumber == 2)
        #expect(outcome.rows.first?.reject == .helperOverlay)

        let moved = ScreenCapture.instantWindowStack(at: pointer, candidates: candidates, screens: [primary, left])
        #expect(moved.screenHeight == primary.height)
    }

    @Test func placementTilesOddDisplays() {
        for width in [899, 1200, 1921] {
            let area = CGRect(x: -width, y: -201, width: width, height: 799)
            for cycle in 0...2 {
                let left = WindowPlacementZone.left.frame(in: area, cycle: cycle)
                let right = WindowPlacementZone.right.frame(in: area, cycle: (3 - cycle) % 3)
                #expect(left.maxX == right.minX)
                #expect(left.union(right) == area)
            }
            for zone in WindowPlacementZone.allCases {
                #expect(area.contains(zone.frame(in: area)))
            }
            #expect(WindowPlacementLayout.zone(at: CGPoint(x: area.midX, y: area.midY), in: area) == .center)
        }
    }

    @Test func placementCenterKeepsSizeWithinTheWorkArea() {
        let area = CGRect(x: -1300, y: 71, width: 1201, height: 811)
        let size = CGSize(width: 420, height: 280)
        let frame = WindowPlacementZone.center.frame(in: area, windowSize: size)
        #expect(frame.size == size)
        #expect(abs(frame.midX - area.midX) <= 0.5)
        #expect(abs(frame.midY - area.midY) <= 0.5)
        let large = CGSize(width: 1600, height: 280)
        let fitted = WindowPlacementZone.center.frame(in: area, windowSize: large)
        #expect(fitted == CGRect(x: area.minX, y: frame.minY, width: area.width, height: large.height))
        let tall = CGSize(width: 420, height: 1000)
        let shortened = WindowPlacementZone.center.frame(in: area, windowSize: tall)
        #expect(shortened == CGRect(x: frame.minX, y: area.minY, width: tall.width, height: area.height))
    }

    @Test func placementDwellRequiresOneContinuousVisit() throws {
        let start = ContinuousClock.now
        func sample(_ milliseconds: Int, x: CGFloat = 0, screenX: CGFloat = 0,
                    after previous: WindowPlacementChoice? = nil) throws -> WindowPlacementChoice {
            let screen = CGRect(x: screenX, y: 0, width: 1200, height: 900)
            let point = CGPoint(x: screen.midX + x, y: screen.midY)
            let pointer = WindowPlacementPointer(location: point, screenFrame: screen, visibleFrame: screen)
            return try #require(WindowPlacementChoice(pointer, windowSize: CGSize(width: 420, height: 280),
                                                       previous: previous, now: start + .milliseconds(milliseconds)))
        }
        let initial = try sample(0)
        let moved = try sample(599, x: 53, after: initial)
        #expect(initial.zone == .center && moved.zone == .center)
        let held = try sample(600, after: moved)
        #expect(held.zone == .maximize && held.frame == held.visibleFrame)
        // Confirmation may be the first sample since entry if the wake-up is late.
        #expect(try sample(650, after: initial).zone == .maximize)
        #expect(try sample(700, x: 53, after: held).zone == .maximize)
        let outside = try sample(700, x: 56, after: held)
        #expect(outside.zone == .right)
        #expect(try sample(701, after: outside).zone == .center)
        let switched = try sample(600, screenX: -1200, after: moved)
        #expect(switched.zone == .center && switched.frame.midX == -600)
        #expect(try sample(1200, screenX: -1200, after: switched).zone == .maximize)
    }

    @Test func snappingHasHysteresisAndKeepsSmallSelections() {
        var snap = SelectionSnapping(targets: [CGRect(x: 100, y: 100, width: 100, height: 100)])
        func x(_ value: CGFloat, anchor: CGFloat = 0) -> CGFloat {
            snap.snap(CGPoint(x: value, y: 0), from: CGPoint(x: anchor, y: 0)).x
        }
        #expect(x(94) == 100)
        #expect(x(109) == 100)
        #expect(x(111) == 111)
        #expect(x(108) == 108)
        #expect(x(99, anchor: 97) == 99)
    }

    @Test func aspectRatiosStayInsideBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 240)
        for ratio in AspectLock.ratios.values {
            let rect = AspectLock.fit(CGRect(x: 180, y: 50, width: 300, height: 60),
                                      ratio: ratio, within: bounds, pixelSide: 2)
            #expect(bounds.contains(rect))
            #expect(abs(rect.width / rect.height - ratio) < 0.0001)
        }
        #expect(AspectLock.ratio(for: 0) == nil)
    }
}
