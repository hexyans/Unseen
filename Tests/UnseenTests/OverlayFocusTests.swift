import Foundation
import Testing
@testable import Unseen

@MainActor
struct OverlayFocusTests {
    private let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
    private let right = CGRect(x: 1440, y: 0, width: 1080, height: 1440)

    @Test func keyboardFocusFollowsTheOuterEdgeOnPresentationAndRefresh() {
        let frames = [main, left, right]
        for (point, expected) in [(CGPoint(x: -500, y: 1079), left), (CGPoint(x: -500, y: 1080), left),
                                  (CGPoint(x: 2520, y: 700), right), (CGPoint(x: 2520, y: 1440), right)] {
            let target = CaptureOverlayController.keyTarget(at: point, in: frames, frame: \.self)
            #expect(target == expected)
        }
    }

    @Test func preferredScreenWinsAndTheSharedEdgeHasOnlyOneOwner() {
        let frames = [left, main, right]
        let seam = CGPoint(x: 0, y: 500)
        #expect(CaptureOverlayController.keyTarget(at: seam, in: frames, frame: \.self) == main)
        let preferred = CaptureOverlayController.keyTarget(at: seam, in: frames, frame: \.self,
                                                            isPreferred: { $0 == self.right })
        #expect(preferred == right)
        let missing = CaptureOverlayController.keyTarget(at: seam, in: [left, main], frame: \.self,
                                                          isPreferred: { $0 == self.right })
        #expect(missing == nil)
        let gap = CGPoint(x: 500, y: 1000)
        #expect(CaptureOverlayController.keyTarget(at: gap, in: frames, frame: \.self) == nil)
        #expect(CaptureOverlayController.keyTarget(at: gap, in: [], frame: \.self) == nil)
    }

    @Test func outerEndsOfSharedEdgesKeepTheirOwnerInEitherOrder() {
        let east = main.offsetBy(dx: main.width, dy: 0)
        let north = main.offsetBy(dx: 0, dy: main.height)
        let corner = CGPoint(x: main.maxX, y: main.maxY)
        for neighbor in [east, north] {
            for frames in [[main, neighbor], [neighbor, main]] {
                let target = CaptureOverlayController.keyTarget(at: corner, in: frames, frame: \.self)
                #expect(target == neighbor)
            }
        }
        let northeast = north.offsetBy(dx: main.width, dy: 0)
        for frames in [[main, east, northeast], [northeast, east, main]] {
            let target = CaptureOverlayController.keyTarget(at: corner, in: frames, frame: \.self)
            #expect(target == northeast)
        }
        for frames in [[main, north, east], [east, north, main]] {
            let target = CaptureOverlayController.keyTarget(at: corner, in: frames, frame: \.self)
            #expect(target == east)
        }
    }

    @Test func panelAtAnOuterCornerStaysBelowTheMenuBarOnThatScreen() throws {
        let pointer = CGPoint(x: right.maxX, y: right.maxY)
        let target = DisplayCoordinates.screen(at: pointer, in: [main, right], frame: \.self)
        let screen = try #require(target)
        let visible = CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: screen.height - 32)
        let size = CGSize(width: 420, height: 540)
        let panel = CGRect(origin: PanelPlacement.origin(pointer: pointer, size: size, visibleFrame: visible), size: size)
        #expect(right.contains(panel))
        #expect(panel.maxX == right.maxX - PanelPlacement.screenInset)
        #expect(panel.maxY == right.maxY - 32 - PanelPlacement.screenInset)
    }
}
