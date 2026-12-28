import AppKit
import Testing
@testable import Unseen

struct AnnotationGeometryTests {
    @Test(arguments: [CGPoint(x: 54, y: 0), CGPoint(x: 0, y: -24)])
    @MainActor func emptyMosaicPreservesRedo(offset: CGPoint) throws {
        let crop = CGRect(x: 180, y: 210, width: 540, height: 240)
        let overlay = CaptureOverlayView(frame: CGRect(x: 0, y: 0, width: 920, height: 520),
                                         mode: .region, prefilledSelection: crop,
                                         showCrosshair: false, rendersOffscreen: true)
        overlay.revealToolbarForTesting()
        let start = CGPoint(x: crop.midX, y: crop.midY)
        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        func drag(to end: CGPoint) throws {
            overlay.mouseDown(with: try event(.leftMouseDown, start))
            overlay.mouseDragged(with: try event(.leftMouseDragged, end))
            overlay.mouseUp(with: try event(.leftMouseUp, end))
        }

        overlay.selectToolForTesting(.line)
        try drag(to: CGPoint(x: start.x + 54, y: start.y))
        let line = try #require(overlay.annotationsForExport.first)
        #expect(line.tool == .line)
        try #require(overlay.undoForTesting())

        overlay.selectToolForTesting(.mosaic)
        try drag(to: CGPoint(x: start.x + offset.x, y: start.y + offset.y))
        #expect(overlay.annotationsForExport.isEmpty)
        #expect(overlay.canRedoForTesting)
        try #require(overlay.redoForTesting())
        #expect(overlay.annotationsForExport == [line])

        try #require(overlay.undoForTesting())
        try drag(to: CGPoint(x: start.x - 54, y: start.y + 24))
        #expect(overlay.annotationsForExport.map(\.tool) == [.mosaic])
        #expect(!overlay.canRedoForTesting)
    }

    @Test func minimumLengthUsesSelectionPointsAndIncludesTheThreshold() {
        let size = CGSize(width: 8, height: 4)
        func accepts(_ tool: AnnotationTool, _ end: CGPoint) -> Bool {
            Annotation(tool: tool, points: [.zero, end], color: .black, lineWidth: 1)
                .hasMinimumGeometry(in: size)
        }
        #expect(!accepts(.line, CGPoint(x: 0, y: 0.6)))
        #expect(accepts(.line, CGPoint(x: 0, y: 0.625)))
        #expect(!accepts(.mosaic, CGPoint(x: 0.125, y: 0.5)))
        #expect(accepts(.mosaic, CGPoint(x: 0.1875, y: 0.5)))
    }

    @Test func mosaicAcceptsNarrowRectanglesAndIndependentMaskRegions() {
        let size = CGSize(width: 100, height: 100)
        func accepts(_ points: [CGPoint]) -> Bool {
            Annotation(tool: .mosaic, points: points, color: .black, lineWidth: 1)
                .hasMinimumGeometry(in: size)
        }
        let invalid = CGPoint(x: CGFloat.nan, y: CGFloat.infinity)
        #expect(!accepts([]))
        #expect(!accepts([invalid]))
        #expect(!accepts([.zero, invalid]))
        #expect(accepts([.zero, CGPoint(x: 0.001, y: 0.3)]))

        // The first and last corners belong to different rectangles in a mask.
        let mask = Annotation.privacyMask([
            CGRect(x: 0.5, y: 0, width: 0.25, height: 0.25),
            CGRect(x: 0, y: 0.5, width: 0.5, height: 0.25),
        ])
        #expect(mask.hasMinimumGeometry(in: size))
    }

    @Test(arguments: [AnnotationTool.pencil, .highlighter])
    func freehandAccumulatesDistanceAcrossFiniteSamples(tool: AnnotationTool) {
        let size = CGSize(width: 8, height: 4)
        var stroke = Annotation(tool: tool, points: [.zero, CGPoint(x: CGFloat.nan, y: 1),
            CGPoint(x: 0.1875, y: 0), CGPoint(x: 1, y: CGFloat.infinity)], color: .black, lineWidth: 1)
        #expect(!stroke.hasMinimumGeometry(in: size))
        stroke.points.append(.zero)
        #expect(stroke.hasMinimumGeometry(in: size))
    }
}
