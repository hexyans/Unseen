import CoreGraphics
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
