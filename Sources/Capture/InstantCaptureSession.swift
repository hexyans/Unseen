import AppKit

/// Resolves the target once per invocation, without creating a selection window.
@MainActor
struct InstantCaptureSession {
    struct Frame {
        let shot: CapturedScreenshot
        let windowNumber: Int?
        let windowFrame: CGRect?
        let point: CGPoint
    }

    let preferences: CapturePreferences

    func capture(_ kind: InstantCaptureKind, pointer: CGPoint?, candidates: [WindowCandidate]?) async throws -> Frame {
        let point = pointer ?? NSEvent.mouseLocation

        // If the history panel was just hidden by the caller, give the window
        // server one frame so it cannot be sampled into the shot. 60 ms is well
        // below perceptible latency and only happens on this path.
        try? await Task.sleep(nanoseconds: 60_000_000)

        var windowNumber: Int?
        var windowFrame: CGRect?
        let shot: CapturedScreenshot

        switch kind {
        case .window:
            let stack: ScreenCapture.WindowStack = candidates.map {
                ScreenCapture.WindowStack(
                    candidates: $0,
                    screenHeight: Self.screen(under: point)?.frame.height ?? 0
                )
            } ?? ScreenCapture.instantWindowStack()

            let outcome = WindowPicker.pick(
                at: point,
                candidates: stack.candidates,
                ownPID: ProcessInfo.processInfo.processIdentifier,
                ownCapturableWindowNumbers: OwnWindowCapture.capturableWindowNumbers,
                screenHeight: stack.screenHeight,
                probe: { ScreenCapture.windowContentProbe(for: $0) }
            )

            DebugLog.log(
                "instant: \(stack.candidates.count) on-screen windows, "
                + "screenHeight=\(Int(stack.screenHeight))"
            )
            for row in outcome.rows {
                DebugLog.log(
                    "instant:   #\(row.windowNumber) "
                    + "\(row.ownerName.isEmpty ? "?" : row.ownerName) "
                    + "\(row.windowName.isEmpty ? "" : "\"\(row.windowName)\" ")"
                    + "layer=\(row.layer) "
                    + "bounds=\(NSStringFromRect(row.bounds)) "
                    + "→ \(row.reject?.rawValue ?? "SELECTED")"
                )
            }

            // iShot never falls back to the screen here: `getImageWindowUnderMouse`
            // always answers with a window or with nothing at all, and
            // `screenShotFromWindowID:` returns nil rather than a desktop
            // shot. Capturing the whole display when the pointer is over a
            // regular application window is precisely the bug this
            // replaces, so the miss is reported instead of hidden.
            guard let target = outcome.pick else {
                DebugLog.log("instant: no window under \(NSStringFromPoint(point)) — refusing")
                throw CaptureError.windowNotFound
            }

            DebugLog.log(
                "instant: picked #\(target.candidate.windowNumber) "
                + "owner=\(target.candidate.ownerName) "
                + "title=\(target.candidate.windowName) "
                + "layer=\(target.candidate.layer) "
                + "rect=\(NSStringFromRect(target.rect)) trimmed=\(target.trimmed)"
            )
            if let id = target.isolatedWindowID {
                shot = try await ScreenCapture.captureWindow(id, includeCursor: preferences.cursor)
            } else {
                guard let screen = Self.screen(under: point) else { throw CaptureError.noDisplay }
                shot = try await ScreenCapture.captureArea(target.rect, on: screen, includeCursor: preferences.cursor)
            }
            windowNumber = target.candidate.windowNumber
            windowFrame = target.rect

        case .fullScreen:
            guard let screen = Self.screen(under: point) else {
                throw CaptureError.noDisplay
            }
            shot = try await ScreenCapture.captureFullScreen(
                screen,
                includeCursor: preferences.cursor
            )
        }
        return Frame(shot: shot, windowNumber: windowNumber, windowFrame: windowFrame, point: point)
    }

    /// The screen containing `point` (global AppKit points). Half-open like
    /// `CGRect.contains`, so a point on a shared edge picks the first screen.
    static func screen(under point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
