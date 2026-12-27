import AppKit
import Testing
@testable import Unseen

@MainActor
struct CaptureOverlayEscapeTests {
    enum Stage: CaseIterable { case initial, panelFocused, hover, dragging, selected }

    private let frame = CGRect(x: 0, y: 0, width: 800, height: 600)

    private func panel(for view: CaptureOverlayView) -> CaptureOverlayPanel {
        _ = NSApplication.shared
        let panel = CaptureOverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
        panel.installOverlay(view)
        #expect(panel.initialFirstResponder === view)
        #expect(panel.firstResponder === view)
        return panel
    }

    private func escape(in panel: CaptureOverlayPanel) throws {
        // Exercise AppKit's responder chain without ordering a window or posting system input.
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                 timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                 characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                                 isARepeat: false, keyCode: 53))
        panel.sendEvent(event)
        #expect(!panel.isVisible && !panel.isKeyWindow)
    }

    @Test(arguments: Stage.allCases)
    func escapeCancelsRegion(_ stage: Stage) throws {
        let view = CaptureOverlayView(frame: frame, mode: .region, showCrosshair: true, rendersOffscreen: true)
        view.setWindowPickCandidatesForTesting([
            WindowCandidate(windowNumber: 71, bounds: frame.insetBy(dx: 15, dy: 20),
                            layer: 0, ownerPID: 1, ownerName: "Fixture", isOwnedBySelf: false)
        ])
        let panel = panel(for: view)
        defer { panel.contentView = nil }
        var cancellations = 0
        view.onCancel = { cancellations += 1 }
        view.onConfirm = { _, _, _ in Issue.record("Escape must not confirm") }

        func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                            timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 1))
        }
        if stage != .initial {
            // Simulate a focus reset during presentation, before any click.
            panel.makeFirstResponder(nil)
            #expect(panel.firstResponder === panel)
        }
        let start = CGPoint(x: 100, y: 160)
        let end = CGPoint(x: 400, y: 340)
        switch stage {
        case .initial, .panelFocused: break
        case .hover:
            view.mouseMoved(with: try mouse(.mouseMoved, at: start))
            #expect(view.hoveredWindowIDForTesting == 71)
        case .dragging, .selected:
            view.mouseDown(with: try mouse(.leftMouseDown, at: start))
            view.mouseDragged(with: try mouse(.leftMouseDragged, at: end))
            if stage == .selected { view.mouseUp(with: try mouse(.leftMouseUp, at: end)) }
            #expect(panel.firstResponder === view)
            #expect(!view.selectionRectForTesting.isEmpty)
        }
        try escape(in: panel)
        #expect(cancellations == 1)
    }

    @Test func panelEscapeClearsSelectedWindowsBeforeCancelling() throws {
        let view = CaptureOverlayView(frame: frame, mode: .region, showCrosshair: false, rendersOffscreen: true)
        let panel = panel(for: view)
        defer { panel.contentView = nil }
        var cancellations = 0
        view.onCancel = { cancellations += 1 }
        _ = view.windowSelection.toggle(71, frame: frame)
        panel.makeFirstResponder(nil)
        try escape(in: panel)
        #expect(view.windowSelection.windows.isEmpty)
        #expect(cancellations == 0)
        try escape(in: panel)
        #expect(cancellations == 1)
    }

    @Test func panelEscapeRespectsSizeEditorAndLiveRecording() throws {
        let crop = frame.insetBy(dx: 100, dy: 100)
        let view = CaptureOverlayView(frame: frame, mode: .region, prefilledSelection: crop, showCrosshair: false,
                                      rendersOffscreen: true, recordingMode: true)
        let panel = panel(for: view)
        defer { panel.contentView = nil }
        view.onCancel = { Issue.record("Escape must not dismiss the overlay") }
        view.beginSizeEditingForTesting()
        #expect(view.isSizeEditingForTesting)
        panel.makeFirstResponder(nil)
        try escape(in: panel)
        #expect(!view.isSizeEditingForTesting && view.committedRect == crop)
        view.beginRecordingUI()
        panel.makeFirstResponder(nil)
        try escape(in: panel)
        #expect(view.isRecordingLiveForTesting)
    }
}
