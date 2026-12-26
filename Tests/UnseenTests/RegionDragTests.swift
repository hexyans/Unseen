import AppKit
import Testing
@testable import Unseen

@MainActor
struct RegionDragTests {
    @Test func trackingAndOptionSnapDuringOneDrag() throws {
        let frame = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let view = CaptureOverlayView(frame: frame, mode: .region, showCrosshair: true, rendersOffscreen: true)
        let window = WindowCandidate(windowNumber: 71, bounds: CGRect(x: 0, y: 0, width: 150, height: 160),
                                     layer: 1, ownerPID: 1, ownerName: "Fixture", isOwnedBySelf: false)
        view.setWindowPickCandidatesForTesting([window])
        func event(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                                            timestamp: 0, windowNumber: 0, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 1))
        }
        func expectCorner(_ point: CGPoint) {
            let rect = view.selectionRectForTesting
            #expect(CGPoint(x: rect.maxX, y: rect.maxY) == point)
            #expect(view.crosshairPointForTesting == point)
        }
        view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 22, y: 24)))
        let edge = CGPoint(x: window.bounds.maxX, y: window.bounds.maxY)
        for target in [CGPoint(x: window.bounds.midX, y: window.bounds.midY), edge, CGPoint(x: frame.midX, y: frame.midY)] {
            for delta in -12...12 {
                let point = CGPoint(x: target.x + CGFloat(delta), y: target.y + CGFloat(delta))
                view.mouseDragged(with: try event(.leftMouseDragged, point))
                expectCorner(point)
            }
        }

        let near = CGPoint(x: 144, y: 154)
        let outside = CGPoint(x: 143, y: 153)
        view.mouseDragged(with: try event(.leftMouseDragged, near, .option))
        expectCorner(edge)
        view.mouseDragged(with: try event(.leftMouseDragged, near))
        expectCorner(near)
        view.mouseDragged(with: try event(.leftMouseDragged, outside, .option))
        expectCorner(outside)
        view.mouseDragged(with: try event(.leftMouseDragged, near, .option))
        expectCorner(edge)
        view.mouseUp(with: try event(.leftMouseUp, near))
        expectCorner(near)
    }
}
