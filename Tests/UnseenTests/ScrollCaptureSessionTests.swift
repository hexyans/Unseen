import AppKit
import Foundation
import Testing
@testable import Unseen

struct ScrollCaptureSessionTests {
    private func screenshot() throws -> CapturedScreenshot {
        let bitmap = try #require(CGContext(
            data: nil, width: 10, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return CapturedScreenshot(image: try #require(bitmap.makeImage()), scale: 2)
    }

    @Test @MainActor func enteringLongImageEditingCannotRedoMasksForThePreviousFrame() throws {
        let frame = CGRect(x: 0, y: 0, width: 1100, height: 760)
        let rect = CGRect(x: 130, y: 190, width: 760, height: 380)
        let view = CaptureOverlayView(frame: frame, mode: .region, prefilledSelection: rect,
                                      showCrosshair: false, rendersOffscreen: true)
        var entered: CGRect?
        view.onStartScroll = { entered = $0 }
        view.revealToolbarForTesting()
        let mark = Annotation.privacyMask([CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2)])
        let first = Annotation(tool: .line, points: [.zero, CGPoint(x: 0.6, y: 0.7)],
                               color: .red, lineWidth: 3)
        let second = Annotation(tool: .line, points: [.zero, CGPoint(x: 0.2, y: 0.4)],
                                color: .blue, lineWidth: 3)
        view.addAnnotationForTesting(first)
        view.addAnnotationForTesting(mark)
        view.performToolbarActionForTesting(.scroll)
        #expect(entered == nil && !view.isScrollActive)
        #expect(view.undoForTesting() && view.redoForTesting())
        #expect(view.annotationsForExport == [first, mark])
        view.addAnnotationForTesting(second)
        view.addAnnotationForTesting(mark)
        for _ in 0..<4 { #expect(view.undoForTesting()) }
        view.performToolbarActionForTesting(.scroll)
        try #require(entered == rect && view.isScrollActive)
        view.presentScrollResult(try screenshot().image)
        #expect(view.redoForTesting() && view.redoForTesting())
        #expect(view.finishAnnotationEditing() == [first, second])
        #expect(!view.canRedoForTesting && !view.redoForTesting())
        view.addAnnotationForTesting(first)
        #expect(view.undoForTesting() && view.redoForTesting())
        #expect(view.finishAnnotationEditing() == [first, second, first])
    }

    @Test func confirmationDuringCompositionUsesLastActionOnce() throws {
        var state = ScrollConfirmation.collecting(nil)
        #expect(state.request(.copy) == .stop)
        #expect(state.request(.saveAs) == .wait)
        for action in [CaptureToolbarAction.copyKeeping, .cancel, .record, .scroll] {
            let delivery = CaptureDelivery(action: action) {
                Issue.record("Only OCR requests may sample the clipboard")
                return OCRRequest(clipboardRevision: 0, autoCopy: false, frontmostPID: nil)
            }
            #expect(state.request(delivery) == .ignore)
        }
        let shot = try screenshot()
        #expect(state.completed(shot) == .deliver(.saveAs))
        #expect(state.completed(shot) == .ignore)
        guard case .editing(let original) = state else {
            Issue.record("Save As must retain an editable original")
            return
        }
        #expect(original.image === shot.image && original.scale == shot.scale)
        let ocr = CaptureDelivery.ocr(OCRRequest(clipboardRevision: 19, autoCopy: true, frontmostPID: 41))
        #expect(state.request(ocr) == .deliver(ocr))
        #expect(state.request(.pin) == .deliver(.pin))
    }

    @Test func latestOCRRequestOwnsTheRevisionUntilResumeOrReplacement() throws {
        var state = ScrollConfirmation.collecting(nil)
        let first = CaptureDelivery.ocr(OCRRequest(clipboardRevision: 7, autoCopy: true, frontmostPID: 21))
        let next = CaptureDelivery.ocr(OCRRequest(clipboardRevision: 9, autoCopy: true, frontmostPID: 22))
        let shot = try screenshot()
        #expect(state.request(first) == .stop)
        #expect(state.request(next) == .wait)
        #expect(state.request(nil) == .ignore)
        #expect(state.completed(shot) == .deliver(next))
        state.resume()
        #expect(state.request(first) == .stop)
        #expect(state.request(.copy) == .wait)
        #expect(state.completed(shot) == .deliver(.copy))
        state.resume()
        #expect(state.request(next) == .stop)
        state.resume()
        #expect(state.completed(shot) == .review)
    }

    @Test func ordinaryStopOnlyPresentsAndResumeReleasesTheOldImage() throws {
        var state = ScrollConfirmation.collecting(nil)
        let first = try screenshot()
        #expect(state.completed(first) == .review)
        #expect(state.request(nil) == .ignore)
        state.resume()
        #expect(state.request(.save) == .stop)
        let second = try screenshot()
        #expect(state.completed(second) == .deliver(.save))
        guard case .editing(let current) = state else {
            Issue.record("missing second image")
            return
        }
        #expect(current.image === second.image && current.image !== first.image)
    }

    @Test func resumedAppendReleasesPreviousCompositeAndPreservesStrips() throws {
        let frame = try screenshot()
        let store = try #require(ScrollStitchStore(frame.image))
        try #require(store.append(frame.image, droppingTop: 60) == 30)
        var state = ScrollConfirmation.collecting(nil)
        weak var previous: CGImage?
        try autoreleasepool {
            let composite = try #require(store.composed())
            previous = composite
            let result = state.completed(CapturedScreenshot(image: composite, scale: frame.scale))
            #expect(result == .review && composite.height == 120)
        }
        #expect(previous != nil)
        state.resume()
        try #require(store.append(frame.image, droppingTop: 60) == 30)
        #expect(previous == nil)
        #expect(store.composed()?.height == 150)
    }

    @Test func resumingBeforeCompositionReturnsClearsThePendingExport() throws {
        var state = ScrollConfirmation.collecting(nil)
        #expect(state.request(.save) == .stop)
        state.resume()
        #expect(state.completed(try screenshot()) == .review)
    }

    @Test func discardedSessionIgnoresLateResultAndFurtherCommands() throws {
        var state = ScrollConfirmation.collecting(nil)
        #expect(state.request(.pin) == .stop)
        state = .discarded
        state.resume()
        #expect(state.completed(try screenshot()) == .ignore)
        #expect(state.request(.save) == .ignore)
    }
}
