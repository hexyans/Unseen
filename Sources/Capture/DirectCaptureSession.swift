import AppKit

/// Full-screen and confirmed-window commands share the same copy and focus
/// behavior. A matching frozen window takes precedence over another read.
@MainActor
enum DirectCaptureSession {
    case fullScreen(NSScreen)
    case window(CGWindowID, snapshot: CapturedScreenshot?)
    case windows([(CGWindowID, CGRect)], snapshot: FrozenWindow?)

    var errorTitle: String {
        if case .window = self { return "窗口截图失败" }
        return "截图失败"
    }

    func capture(
        includeCursor: () -> Bool,
        readWindow: (CGWindowID, Bool) async throws -> CapturedScreenshot = { id, cursor in
            try await ScreenCapture.captureWindow(id, includeCursor: cursor)
        }
    ) async throws -> (shot: CapturedScreenshot, frame: CGRect?) {
        switch self {
        case .fullScreen(let screen):
            let shot = try await ScreenCapture.captureFullScreen(screen, includeCursor: includeCursor())
            return (shot, screen.frame)

        case .window(let id, let snapshot):
            let shot: CapturedScreenshot
            if let snapshot { shot = snapshot }
            else { shot = try await readWindow(id, includeCursor()) }
            DebugLog.log("window-pick: captured window \(id) pixels=\(shot.image.width)×\(shot.image.height)")
            return (shot, nil)

        case .windows(let selection, let snapshot):
            // Let the panels leave the compositor before reading windows in click order.
            try await Task.sleep(for: .milliseconds(140))
            let cursor = includeCursor()
            let result = try await MultiWindowComposer.capture(selection) { id in
                if let snapshot, let frame = selection.first(where: { $0.0 == id })?.1,
                   let shot = snapshot.image(for: id, in: frame) {
                    return shot
                }
                return try await readWindow(id, cursor)
            }
            DebugLog.log(
                "multi-window: composed \(selection.count) window(s) "
                + "\(result.shot.image.width)×\(result.shot.image.height) px"
            )
            return (result.shot, result.frame)
        }
    }
}
