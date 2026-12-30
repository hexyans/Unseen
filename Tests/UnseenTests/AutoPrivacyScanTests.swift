import AppKit
import Testing
@testable import Unseen

@MainActor
struct AutoPrivacyScanTests {
    private let screen = CGRect(x: 0, y: 0, width: 960, height: 640)
    private let start = CGPoint(x: 120, y: 160)
    private let end = CGPoint(x: 620, y: 480)
    private var window: WindowCandidate {
        WindowCandidate(windowNumber: 71, bounds: screen.insetBy(dx: 60, dy: 70),
                        layer: 0, ownerPID: 1, ownerName: "Fixture", isOwnedBySelf: false)
    }

    private func withSettings(_ body: (AppSettings) throws -> Void) throws {
        let suite = "UnseenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.capture.autoPrivacyScan = true
        try body(settings)
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: 0,
                                        windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func review(in view: CaptureOverlayView) -> PrivacyReviewView? {
        view.subviews.compactMap { $0 as? PrivacyReviewView }.first
    }

    private func fullScreenKey() throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: 0, context: nil, characters: "f",
                                      charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
    }

    private func select(_ view: CaptureOverlayView, from a: CGPoint, to b: CGPoint,
                        flags: NSEvent.ModifierFlags = []) throws {
        view.mouseDown(with: try mouse(.leftMouseDown, a, flags))
        if a != b { view.mouseDragged(with: try mouse(.leftMouseDragged, b, flags)) }
        #expect(review(in: view) == nil)
        view.mouseUp(with: try mouse(.leftMouseUp, b, flags))
    }

    @Test func dragPreviewsOnlyNewSelectionsAndKeepsManualReview() throws {
        try withSettings { settings in
            let view = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: true,
                                          rendersOffscreen: true, settings: settings)
            view.onConfirm = { _, _, _ in Issue.record("Review must not export the capture") }
            try select(view, from: start, to: end)
            let preview = try #require(review(in: view))
            #expect(!view.isToolbarVisibleForTesting && !view.isIndicatorVisibleForTesting)
            for flags: NSEvent.ModifierFlags in [.control, []] {
                view.flagsChanged(with: try #require(NSEvent.keyEvent(with: .flagsChanged, location: .zero,
                    modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                    characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 59)))
            }
            #expect(!view.isToolbarSuppressedForTesting)
            view.revealToolbarForTesting()
            #expect(!view.isToolbarVisibleForTesting && !view.isIndicatorVisibleForTesting)
            let box = CGRect(x: 0.25, y: 0.125, width: 0.5, height: 0.25)
            preview.show([box])
            #expect(view.annotationsForExport.isEmpty)
            view.pressReturnForTesting()
            #expect(view.annotationsForExport == [.privacyMask([box])])
            #expect(view.isToolbarVisibleForTesting && view.isIndicatorVisibleForTesting)
            #expect(view.undoForTesting())
            #expect(view.annotationsForExport.isEmpty)
            try select(view, from: end, to: CGPoint(x: 640, y: 490))
            #expect(review(in: view) == nil)
            try select(view, from: CGPoint(x: 300, y: 300), to: CGPoint(x: 320, y: 310))
            #expect(review(in: view) == nil)
            try select(view, from: CGPoint(x: 800, y: 200), to: end)
            #expect(review(in: view) != nil)
            view.cancelOperation(nil)
            #expect(review(in: view) == nil && view.annotationsForExport.isEmpty)
            #expect(view.isToolbarVisibleForTesting && view.isIndicatorVisibleForTesting)
            #expect(view.performMoreMenuForTesting(title: "智能打码…"))
            #expect(review(in: view) != nil)
            view.cancelOperation(nil)
        }
    }

    @Test func regionWindowClickAndFullScreenKeyOpenReview() throws {
        try withSettings { settings in
            let view = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: false,
                                          rendersOffscreen: true, settings: settings)
            view.setWindowPickCandidatesForTesting([window])
            try select(view, from: start, to: start)
            #expect(view.committedRect == window.bounds)
            #expect(review(in: view) != nil)
            view.cancelOperation(nil)

            let full = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: false,
                                          rendersOffscreen: true, settings: settings)
            full.keyDown(with: try fullScreenKey())
            #expect(full.committedRect == screen)
            #expect(review(in: full) != nil)
            full.cancelOperation(nil)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func reviewHidesTheLoupe(showCrosshair: Bool, fullScreen: Bool) throws {
        try withSettings { settings in
            let snapshot = try #require(CGContext(data: nil, width: Int(screen.width), height: Int(screen.height),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
            let view = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: showCrosshair,
                                          rendersOffscreen: true, windowPickEnabled: false, settings: settings)
            view.setLoupeImageForTesting(snapshot, scale: CGSize(width: 1, height: 1))
            view.mouseMoved(with: try mouse(.mouseMoved, CGPoint(x: 460, y: 310)))
            #expect(view.isLoupeVisibleForTesting)
            if fullScreen {
                view.keyDown(with: try fullScreenKey())
            } else {
                try select(view, from: start, to: end)
            }
            #expect(review(in: view) != nil)
            #expect(view.isLoupeHiddenForTesting && view.loupePointForTesting == nil)
            view.cancelOperation(nil)
            if !fullScreen {
                try select(view, from: .zero, to: .zero)
                view.mouseMoved(with: try mouse(.mouseMoved, start))
                #expect(view.isLoupeVisibleForTesting)
            }
        }
    }

    @Test func fullScreenKeyCannotStartAReviewMidGesture() throws {
        try withSettings { settings in
            let view = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: false,
                                          rendersOffscreen: true, settings: settings)
            view.mouseDown(with: try mouse(.leftMouseDown, start))
            view.keyDown(with: try fullScreenKey())
            #expect(review(in: view) == nil)
            view.mouseDragged(with: try mouse(.leftMouseDragged, end))
            view.mouseUp(with: try mouse(.leftMouseUp, end))
            #expect(view.committedRect == CGRect(x: 120, y: 160, width: 500, height: 320))
            #expect(review(in: view) != nil)
            view.cancelOperation(nil)
        }
    }

    @Test func disabledSettingAndEmptyOrPrefilledSelectionsStayEditable() throws {
        try withSettings { settings in
            let view = CaptureOverlayView(frame: screen, mode: .region, prefilledSelection: screen.insetBy(dx: 240, dy: 180),
                                          showCrosshair: false, rendersOffscreen: true, windowPickEnabled: false, settings: settings)
            #expect(review(in: view) == nil)
            try select(view, from: start, to: start)
            #expect(view.committedRect == nil && review(in: view) == nil)
            settings.capture.autoPrivacyScan = false
            try select(view, from: start, to: end)
            #expect(review(in: view) == nil && view.isToolbarVisibleForTesting)
            #expect(view.performMoreMenuForTesting(title: "智能打码…"))
            #expect(review(in: view) != nil)
            view.cancelOperation(nil)
        }
    }

    @Test func shiftSelectedWindowsKeepReturnAfterDraggingFromEmptySpace() throws {
        try withSettings { settings in
            let view = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: false,
                                          rendersOffscreen: true, settings: settings)
            view.setWindowPickCandidatesForTesting([window])
            var confirmed: [CGWindowID] = []
            view.onWindowsConfirmed = { confirmed = $0.map(\.id) }
            try select(view, from: start, to: start, flags: .shift)
            #expect(view.selectedWindowIDsForTesting == [71])
            try select(view, from: CGPoint(x: 10, y: 10), to: end, flags: .shift)
            #expect(review(in: view) == nil)
            #expect(view.committedRect == nil)
            view.pressReturnForTesting()
            #expect(confirmed == [71])
            try select(view, from: start, to: end)
            #expect(view.selectedWindowIDsForTesting.isEmpty && review(in: view) != nil)
            view.cancelOperation(nil)
        }
    }

    @Test func specialCaptureModesKeepTheirOwnSelectionActions() throws {
        try withSettings { settings in
            let ocr = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: false,
                                         rendersOffscreen: true, autoConfirmOnSelectionEnd: true,
                                         windowPickEnabled: false, settings: settings)
            var action: CaptureToolbarAction?
            ocr.onConfirm = { _, _, selected in action = selected }
            try select(ocr, from: start, to: end)
            #expect(action == .ocr && review(in: ocr) == nil)

            for scroll in [false, true] {
                let view = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: false,
                                              rendersOffscreen: true, autoConfirmOnSelectionEnd: true,
                                              windowPickEnabled: false, scrollMode: scroll, settings: settings)
                var selection: CGRect?
                view.onSelectionDrawn = { rect, _ in selection = rect }
                try select(view, from: start, to: end)
                #expect(selection == view.committedRect && selection != nil)
                #expect(review(in: view) == nil)
            }

            let recording = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: false,
                                               rendersOffscreen: true, recordingMode: true, settings: settings)
            try select(recording, from: start, to: end)
            #expect(recording.committedRect != nil && review(in: recording) == nil)

            let picker = CaptureOverlayView(frame: screen, mode: .region, showCrosshair: false,
                                            rendersOffscreen: true, startsInWindowPick: true, settings: settings)
            picker.setWindowPickCandidatesForTesting([window])
            var picked: CGWindowID?
            picker.onWindowPicked = { target, _ in picked = target.id }
            try select(picker, from: start, to: start)
            #expect(picked == 71 && review(in: picker) == nil)

            let multi = CaptureOverlayView(frame: screen, mode: .multiWindow, showCrosshair: false,
                                           rendersOffscreen: true, settings: settings)
            multi.setWindowPickCandidatesForTesting([window])
            try select(multi, from: start, to: start)
            #expect(multi.selectedWindowIDsForTesting == [71] && review(in: multi) == nil)
        }
    }
}
