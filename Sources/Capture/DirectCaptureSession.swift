import AppKit

/// Full-screen and confirmed-window commands share the same copy and focus
/// behavior. A matching frozen window takes precedence over another read.
@MainActor
enum DirectCaptureSession {
    case fullScreen(NSScreen)
    case window(WindowIdentity, frame: CGRect, snapshot: FrozenWindow?)
    case windows([MultiWindowSelection.Entry], snapshot: FrozenWindow?)

    var errorTitle: String {
        if case .window = self { return "窗口截图失败" }
        return "截图失败"
    }

    func capture(
        includeCursor: () -> Bool,
        readWindow: (WindowIdentity, Bool) async throws -> CapturedScreenshot = { target, cursor in
            try await ScreenCapture.captureWindow(target.id, expectedOwnerPID: target.ownerPID, includeCursor: cursor)
        }
    ) async throws -> (shot: CapturedScreenshot, frame: CGRect?) {
        switch self {
        case .fullScreen(let screen):
            let shot = try await ScreenCapture.captureFullScreen(screen, includeCursor: includeCursor())
            return (shot, screen.frame)

        case .window(let target, let frame, let snapshot):
            try Task.checkCancellation()
            let shot: CapturedScreenshot
            if let frozen = snapshot?.image(for: target, in: frame) { shot = frozen }
            else { shot = try await readWindow(target, includeCursor()) }
            try Task.checkCancellation()
            DebugLog.log("window-pick: captured window \(target.id) pixels=\(shot.image.width)×\(shot.image.height)")
            return (shot, nil)

        case .windows(let selection, let snapshot):
            // Let the panels leave the compositor before reading windows in click order.
            try await Task.sleep(for: .milliseconds(140))
            let cursor = includeCursor()
            let result = try await MultiWindowComposer.capture(selection) { entry in
                if let shot = snapshot?.image(for: entry.identity, in: entry.frame) { return shot }
                return try await readWindow(entry.identity, cursor)
            }
            DebugLog.log(
                "multi-window: composed \(selection.count) window(s) "
                + "\(result.shot.image.width)×\(result.shot.image.height) px"
            )
            return (result.shot, result.frame)
        }
    }
}
