import AppKit
import CoreGraphics

/// One window as the window picker sees it.
///
/// `bounds` is in the **same coordinate space as the point passed to
/// `WindowPicker.pick(at:)`**. The instant-capture data source converts
/// Quartz's top-left frames into AppKit's bottom-left global points so the
/// picker and `NSEvent.mouseLocation` share one space; the overlay keeps them
/// in its own screen-local space.
struct WindowCandidate: Equatable, Sendable {
    let windowNumber: Int
    let bounds: CGRect
    let layer: Int
    let ownerPID: pid_t
    let ownerName: String
    /// Window title as the window server reports it (often empty for utility
    /// windows). The hover capsule prefers it over the owner name, matching
    /// iShot's window picker.
    var windowName: String = ""
    let isOwnedBySelf: Bool

    func matchesPlacement(of other: WindowCandidate) -> Bool {
        windowNumber == other.windowNumber && ownerPID == other.ownerPID
            && bounds == other.bounds && layer == other.layer
    }

    /// The system bar can have an empty title. Its window contains only the
    /// foreground glyphs, so the backdrop must come from the display.
    var isMenuBar: Bool {
        layer == 24 && (ownerName == "Window Server" || ownerName == "WindowServer"
                        || (ownerName.isEmpty && windowName == "Menubar"))
    }
}

/// What measuring a window's bitmap said about its real content.
///
/// iShot's `+[Global calcuateRealRectFromIMageRef:withOriginalRect:]` renders
/// the window and walks its pixels; a window whose opaque content collapses to
/// nothing is discarded instead of being captured as a ghost rectangle.
enum WindowContentProbe: Equatable, Sendable {
    /// The window ID now belongs to a different process. Never select it
    /// or a window underneath the user's intended target.
    case identityChanged
    /// The window was resized between hit testing and measurement.
    case sizeChanged
    /// No bitmap could be rendered for the window (no screen-recording grant,
    /// window gone, offscreen). iShot keeps the window in this case: it only
    /// drops a window when the probe returned an image whose content was empty.
    case unavailable
    /// The image existed but its content rect collapsed (`NSZeroRect`).
    case empty
    /// Real content rect, in the same coordinate space as `bounds`.
    case content(CGRect)
}

/// Why one window of the on-screen stack did not become the target.
///
/// The picker reports every drop so `DebugLog` can print a per-candidate
/// ledger; "the picker found nothing" then names the failing condition instead
/// of being guessed at.
enum WindowReject: String, Sendable {
    /// A different process now owns the candidate's window ID.
    case identityChanged
    /// The window was resized between hit testing and measurement.
    case sizeChanged
    /// A window this process owns that is capture chrome — the overlay, the
    /// clipboard panel, a pin, the recording indicator, a HUD, the cue. The
    /// app's own main window is **not** rejected: it is ordinary content the
    /// user may screenshot (see `OwnWindowCapture`).
    case ownWindow
    /// iShot's hard-coded helper overlays: LyricsX, HazeOver, TencentMeeting,
    /// and the Window Server cursor.
    case helperOverlay
    /// Layer < 0 windows are the desktop; iShot only accepts them for the
    /// wallpaper windows themselves.
    case desktopNotWallpaper
    /// A layer-25 status item already included in the composited menu bar.
    case cursorMirror
    /// The bitmap's opaque content was empty or thinner than 10 pt.
    case emptyContent
    /// The pointer was not inside the window's frame.
    case notUnderPointer
    /// The frame contained the pointer but the trimmed content rect did not —
    /// the window's real pixels are somewhere else (a Dock that reports a
    /// full-screen frame, a window whose only opaque part is a title bar).
    case contentElsewhere
}

/// The window the pointer selects plus the rectangle to highlight and capture.
struct WindowPick: Equatable, Sendable {
    let candidate: WindowCandidate
    /// Window bounds, or the trimmed content rect when the bitmap's opaque area
    /// differed from the frame by more than 5 pt (iShot's
    /// `mappingWindowByiShot` rect adjustment).
    let rect: CGRect
    let trimmed: Bool

    /// A nil ID means to sample the selected rectangle from the display.
    var isolatedWindowID: CGWindowID? {
        candidate.isMenuBar ? nil : CGWindowID(candidate.windowNumber)
    }
}

/// One candidate's fate, for the debug ledger.
struct WindowPickRow: Equatable, Sendable {
    let windowNumber: Int
    let ownerName: String
    let windowName: String
    let layer: Int
    let bounds: CGRect
    /// `nil` when this row is the one the pointer selected.
    let reject: WindowReject?
}

/// Result of one hit test: the pick (if any) and every row that lost.
struct WindowPickOutcome: Equatable, Sendable {
    var pick: WindowPick?
    var rows: [WindowPickRow]

    var changedWindowNumber: Int? {
        guard let last = rows.last, last.reject == .identityChanged || last.reject == .sizeChanged else { return nil }
        return last.windowNumber
    }
}

/// Own-process windows the window picker may still select.
///
/// The picker drops every window this process owns — the capture overlay, the
/// clipboard panel, pins, the recording indicator, HUDs, the cue ring — because
/// they are drawn *for* the capture: an overlay that picked itself would
/// photograph its own dimming layer. The app's **main window** is the one
/// exception. It is ordinary content (历史记录 / 设置 / 截图页), the user may
/// legitimately want to screenshot it, and it never covers the overlay.
///
/// The allow-list is derived from the live window rather than registered when
/// windows are created. A registered number can only go stale, and a deny-list
/// fails *open*: a future chrome window that nobody registered would become
/// capturable — exactly the "the shot contains our own overlay" bug. Deriving
/// the answer from `MainWindow` keeps every other own window excluded by
/// default, and a new capture window needs no code at all.
///
/// `MainWindowController` owns exactly one `MainWindow`; only a *visible* one
/// counts, because the picker can only ever see on-screen windows (and that
/// also keeps a closed window's number from enabling an unrelated window if
/// the window server ever reuses it).
@MainActor
enum OwnWindowCapture {
    /// The window numbers `WindowPicker` may select even though this process
    /// owns them. Empty until the app's main window is on screen.
    static var capturableWindowNumbers: Set<Int> {
        numbers(in: NSApp.windows)
    }

    nonisolated static func isCaptureChrome(
        windowNumber: CGWindowID,
        ownerPID: pid_t?,
        ownPID: pid_t,
        capturable: Set<Int>
    ) -> Bool {
        ownerPID == ownPID && !capturable.contains(Int(windowNumber))
    }

    nonisolated static func isRecordingChrome(
        windowNumber: CGWindowID, ownerPID: pid_t?, ownPID: pid_t,
        mainWindows: Set<Int>, cameraWindows: Set<CGWindowID>
    ) -> Bool {
        isCaptureChrome(windowNumber: windowNumber, ownerPID: ownerPID, ownPID: ownPID, capturable: mainWindows)
            && !cameraWindows.contains(windowNumber)
    }

    /// The same rule over an explicit window list, so callers and the self test
    /// can state the policy without depending on what else is on screen.
    static func numbers(in windows: [NSWindow]) -> Set<Int> {
        var numbers: Set<Int> = []
        for window in windows where window is MainWindow {
            guard window.isVisible, window.windowNumber > 0 else { continue }
            numbers.insert(window.windowNumber)
        }
        return numbers
    }
}

/// Pure window hit-testing shared by the instant capture path (`⌃⌥⌘W`) and the
/// overlay's window picker/confirmation modes.
///
/// The rules are a line-by-line port of iShot's
/// `+[NSImage getImageWindowUnderMouse]` (0x10003e438). In order, for every
/// window of `CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly)`,
/// front-most first:
///
/// 1. skip windows this process owns, except the main window (documented
///    deviation: iShot has no such rule because its own capture surface is not
///    in the stack it walks). The exception is what lets the user screenshot
///    Unseen's own history/settings page; the overlay, panels, pins
///    and HUDs stay excluded. `OwnWindowCapture` is the allow-list;
/// 2. skip iShot's hard-coded helper overlays — LyricsX at layer 3 whose height
///    equals the pointer screen's height, the Window Server `Cursor` mirror,
///    TencentMeeting / 腾讯会议 at layer 1000, and HazeOver at layer 0 whose
///    height equals the pointer screen's height;
/// 3. skip negative layers unless the window is a wallpaper
///    (`Desktop Picture -…` / `Wallpaper-…`); the desktop is not capturable;
/// 4. skip status items within the menu bar under the pointer;
/// 5. for layer ≥ 1 (other than the menu bar itself), measure the bitmap's
///    opaque content: drop the window when that content is under 10 pt on
///    either side, and otherwise use the content rect when it differs from the
///    frame by more than 5 pt;
/// 6. keep only windows whose rectangle contains the pointer;
/// 7. the first survivor wins (the list is front-to-back).
///
/// There is deliberately **no** "layer must be 0" rule and **no** 40 pt
/// minimum: those were guesses, and they are exactly why ordinary layered
/// windows (many Electron apps, HUD-style tool windows) were invisible to the
/// picker. iShot's only size rule is the 10 pt content floor.
enum WindowPicker {
    /// iShot hard-codes these owner names; nothing here is a heuristic.
    static let helperOverlayOwners: Set<String> = [
        "LyricsX", "HazeOver", "TencentMeeting", "腾讯会议", "Cursor"
    ]

    static func isSystemOverlay(ownerName: String) -> Bool {
        helperOverlayOwners.contains(ownerName)
            || ownerName == "Window Server"
            || ownerName == "WindowServer"
    }

    /// The picker in one call. `screenHeight` is the pointer screen's frame
    /// height (iShot uses `[NSScreen currentScreenForMouseLocation].frame`);
    /// `ownCapturableWindowNumbers` names the own-process windows that are
    /// content rather than capture chrome (production passes
    /// `OwnWindowCapture.capturableWindowNumbers`; the default `[]` rejects
    /// every own window, which keeps the pure rule explicit in tests).
    static func pick(
        at point: CGPoint,
        candidates: [WindowCandidate],
        ownPID: pid_t,
        ownCapturableWindowNumbers: Set<Int> = [],
        screenHeight: CGFloat = 0,
        stoppingBefore: Int? = nil,
        probe: (WindowCandidate) -> WindowContentProbe = { _ in .unavailable }
    ) -> WindowPickOutcome {
        var search = Search(at: point, candidates: candidates, ownPID: ownPID,
                            ownCapturableWindowNumbers: ownCapturableWindowNumbers, screenHeight: screenHeight,
                            stoppingBefore: stoppingBefore)
        var measured: WindowContentProbe?
        while true {
            switch search.advance(measured) {
            case .measure(let candidate): measured = probe(candidate)
            case .finished(let outcome): return outcome
            }
        }
    }

    /// A front-to-back search can pause at a layered window without evaluating
    /// the preceding windows again. Only settled candidates have ledger rows.
    struct Search: Sendable {
        enum Step: Equatable, Sendable {
            case measure(WindowCandidate)
            case finished(WindowPickOutcome)
        }

        private let point: CGPoint
        private let candidates: [WindowCandidate]
        private let ownPID: pid_t
        private let ownCapturableWindowNumbers: Set<Int>
        private let screenHeight: CGFloat
        private let stoppingBefore: Int?
        private var pending: WindowCandidate?
        private var outcome = WindowPickOutcome(pick: nil, rows: [])

        init(at point: CGPoint, candidates: [WindowCandidate], ownPID: pid_t,
             ownCapturableWindowNumbers: Set<Int> = [], screenHeight: CGFloat = 0, stoppingBefore: Int? = nil) {
            self.point = point
            self.candidates = candidates
            self.ownPID = ownPID
            self.ownCapturableWindowNumbers = ownCapturableWindowNumbers
            self.screenHeight = screenHeight
            self.stoppingBefore = stoppingBefore
        }

        func resolve(isolation: isolated (any Actor)? = #isolation,
                     using measure: (WindowCandidate) async -> WindowContentProbe) async -> WindowPickOutcome? {
            var search = self
            var measured: WindowContentProbe?
            while !Task.isCancelled {
                switch search.advance(measured) {
                case .measure(let candidate): measured = await measure(candidate)
                case .finished(let outcome): return outcome
                }
            }
            return nil
        }

        mutating func advance(_ measured: WindowContentProbe? = nil) -> Step {
            if let pending {
                guard let measured else { return .measure(pending) }
                self.pending = nil
                consider(pending, measured)
            }
            while outcome.pick == nil, outcome.changedWindowNumber == nil,
                  outcome.rows.count < candidates.count {
                let candidate = candidates[outcome.rows.count]
                // A removed Shift marker consumes the press at its stack
                // position. Keep the full list for earlier menu-bar checks.
                if candidate.windowNumber == stoppingBefore { break }
                if let reason = rejectionBeforeMeasurement(candidate) {
                    record(candidate, reason)
                } else if candidate.layer >= 1, candidate.layer != 24 {
                    pending = candidate
                    return .measure(candidate)
                } else {
                    consider(candidate, .unavailable)
                }
            }
            return .finished(outcome)
        }

        private mutating func record(_ candidate: WindowCandidate, _ reason: WindowReject?) {
            outcome.rows.append(
                WindowPickRow(
                    windowNumber: candidate.windowNumber,
                    ownerName: candidate.ownerName,
                    windowName: candidate.windowName,
                    layer: candidate.layer,
                    bounds: candidate.bounds,
                    reject: reason
                )
            )
        }

        private func rejectionBeforeMeasurement(_ candidate: WindowCandidate) -> WindowReject? {
            // Own windows are capture chrome (overlay, panel, pins, HUDs) and
            // are dropped; the app's main window is content and falls through
            // to the ordinary rules below like any other application window.
            let ownedBySelf = candidate.isOwnedBySelf
                || (ownPID != 0 && candidate.ownerPID == ownPID)
            if ownedBySelf,
               !ownCapturableWindowNumbers.contains(candidate.windowNumber) {
                return .ownWindow
            }

            if isHelperOverlay(candidate, screenHeight: screenHeight) {
                return .helperOverlay
            }

            if candidate.layer < 0, !isWallpaper(candidate) {
                return .desktopNotWallpaper
            }

            // Cheap hit test first: trimming only ever shrinks the rectangle,
            // so a pointer outside the frame cannot be inside the content.
            // This keeps the expensive bitmap probe off the mouse-move path.
            guard candidate.bounds.contains(point) else {
                return .notUnderPointer
            }

            // Matching height alone also hides unrelated floating windows on
            // this or another display. Only skip an item on the actual bar.
            if candidate.layer == 25,
               candidates.contains(where: { $0.isMenuBar && $0.bounds.contains(candidate.bounds) }) {
                return .cursorMirror
            }
            return nil
        }

        private mutating func consider(_ candidate: WindowCandidate, _ measured: WindowContentProbe) {
            var rect = candidate.bounds
            var trimmed = false
            switch measured {
            case .identityChanged:
                return record(candidate, .identityChanged)
            case .sizeChanged:
                return record(candidate, .sizeChanged)
            case .unavailable:
                break
            case .empty:
                return record(candidate, .emptyContent)
            case .content(let content):
                guard content.width >= WindowContentMeasure.minimumSide,
                      content.height >= WindowContentMeasure.minimumSide else {
                    return record(candidate, .emptyContent)
                }
                // iShot: only adopt the trimmed rect on a >5 pt mismatch.
                if abs(content.width - candidate.bounds.width) > 5
                    || abs(content.height - candidate.bounds.height) > 5 {
                    guard content.contains(point) else { return record(candidate, .contentElsewhere) }
                    rect = content
                    trimmed = true
                }
            }

            record(candidate, nil)
            outcome.pick = WindowPick(candidate: candidate, rect: rect, trimmed: trimmed)
        }
    }

    /// Convenience wrapper for callers that only need the candidate.
    static func window(
        under point: CGPoint,
        candidates: [WindowCandidate],
        ownPID: pid_t,
        ownCapturableWindowNumbers: Set<Int> = [],
        screenHeight: CGFloat = 0,
        probe: (WindowCandidate) -> WindowContentProbe = { _ in .unavailable }
    ) -> WindowCandidate? {
        pick(
            at: point,
            candidates: candidates,
            ownPID: ownPID,
            ownCapturableWindowNumbers: ownCapturableWindowNumbers,
            screenHeight: screenHeight,
            probe: probe
        ).pick?.candidate
    }

    /// iShot's four hard-coded skips. Each one needs both the layer/name and,
    /// for the two full-screen helpers, the pointer screen's height — the same
    /// conjunction the binary uses, so a small LyricsX window stays pickable.
    private static func isHelperOverlay(
        _ candidate: WindowCandidate,
        screenHeight: CGFloat
    ) -> Bool {
        if candidate.layer == 3,
           candidate.ownerName == "LyricsX",
           screenHeight > 0,
           candidate.bounds.height == screenHeight {
            return true
        }
        if candidate.windowName == "Cursor",
           candidate.ownerName == "Window Server" || candidate.ownerName == "WindowServer" {
            return true
        }
        if candidate.layer == 1000,
           candidate.ownerName == "TencentMeeting" || candidate.ownerName == "腾讯会议" {
            return true
        }
        if candidate.layer == 0,
           candidate.ownerName == "HazeOver",
           screenHeight > 0,
           candidate.bounds.height == screenHeight {
            return true
        }
        return false
    }

    private static func isWallpaper(_ candidate: WindowCandidate) -> Bool {
        candidate.windowName.hasPrefix("Desktop Picture -")
            || candidate.windowName.hasPrefix("Wallpaper-")
            || candidate.ownerName.hasPrefix("Desktop Picture -")
            || candidate.ownerName.hasPrefix("Wallpaper-")
    }
}

/// Port of iShot's `+[Global calcuateRealRectFromIMageRef:withOriginalRect:]`
/// (0x10000d510): find the opaque content rectangle inside a window bitmap.
///
/// The source rasterises every 2 points, counts a sample as "content" when its
/// alpha byte is at least 0xA9, and returns `NSZeroRect` when more than 99 % of
/// the samples are translucent or when the whole bitmap is one uniform,
/// non-opaque colour. That zero rect is what `getImageWindowUnderMouse`
/// translates into "this window has no content, drop it".
enum WindowContentMeasure {
    /// Alpha threshold the binary compares against (`0xA9`).
    static let alphaFloor: UInt8 = 0xA9
    /// Content thinner than this on either side is discarded by the caller.
    static let minimumSide: CGFloat = 10

    /// - Parameters:
    ///   - image: the isolated window bitmap.
    ///   - originalRect: the window frame in bottom-left AppKit points.
    /// - Returns: the content rect, or `.zero` when the bitmap is empty.
    static func contentRect(of image: CGImage, in originalRect: CGRect) -> CGRect {
        let pixelWidth = image.width
        let pixelHeight = image.height
        guard pixelWidth > 0, pixelHeight > 0, !originalRect.isEmpty else { return .zero }
        // Quartz commonly returns BGRA. The alpha byte moves for ARGB or
        // ABGR, and a padding byte must never be mistaken for transparency.
        guard image.bitsPerPixel == 32, image.bitsPerComponent == 8 else { return originalRect }
        let littleEndian = image.bitmapInfo.contains(.byteOrder32Little)
        let alphaOffset: Int
        switch image.alphaInfo {
        case .first, .premultipliedFirst: alphaOffset = littleEndian ? 3 : 0
        case .last, .premultipliedLast: alphaOffset = littleEndian ? 0 : 3
        default: return originalRect
        }
        guard let data = image.dataProvider?.data as Data? else { return originalRect }

        let bytesPerRow = image.bytesPerRow
        let pixelStride = bytesPerRow / 4
        // SCK rounds the two dimensions independently. A small width
        // difference can otherwise move a tall window's lower edge.
        let scaleX = CGFloat(pixelWidth) / originalRect.width
        let scaleY = CGFloat(pixelHeight) / originalRect.height
        guard scaleX > 0, scaleY > 0, pixelStride >= pixelWidth,
              let horizontal = Int(exactly: (2 * scaleX).rounded()),
              let vertical = Int(exactly: (2 * scaleY).rounded()) else { return .zero }

        let stepX = max(1, horizontal), stepY = max(1, vertical)
        var samples: CGFloat = 0
        var translucentSamples: CGFloat = 0
        var firstPixel = 0
        var uniform = true
        var allNonOpaque = true
        var minX = Int.max
        var maxX = Int.min
        var minY = Int.max
        var maxY = Int.min

        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            var y = 0
            while y < pixelHeight {
                var x = 0
                while x < pixelWidth {
                    let offset = y * bytesPerRow + x * 4
                    guard offset + 3 < raw.count else { break }
                    let alpha = bytes[offset + alphaOffset]
                    let pixel = Int(bytes[offset])
                        | Int(bytes[offset + 1]) << 8
                        | Int(bytes[offset + 2]) << 16
                        | Int(bytes[offset + 3]) << 24
                    samples += 1
                    if x == 0, y == 0 {
                        firstPixel = pixel
                    } else if pixel != firstPixel {
                        uniform = false
                    }
                    if alpha == 0xFF { allNonOpaque = false }

                    if alpha < alphaFloor {
                        translucentSamples += 1
                    } else {
                        minX = min(minX, x)
                        maxX = max(maxX, x)
                        minY = min(minY, y)
                        maxY = max(maxY, y)
                    }
                    x += stepX
                }
                y += stepY
            }
        }

        guard samples > 0 else { return .zero }
        // iShot: `v25/v20 > 0.99 || (uniform && no fully-opaque pixel)`.
        if translucentSamples / samples > 0.99 || (uniform && allNonOpaque) { return .zero }
        guard minX <= maxX, minY <= maxY else { return .zero }

        let originX = (Int(CGFloat(minX) / scaleX + 0.5) - 2)
        let originY = (Int(CGFloat(minY) / scaleY + 0.5) - 2)
        let maxScaledX = Int(CGFloat(maxX) / scaleX + 0.5) + 2
        let maxScaledY = Int(CGFloat(maxY) / scaleY + 0.5) + 2
        // Image rows start at the top. Flip the lower edge back to AppKit
        // coordinates and keep the two-point sample margin inside the frame.
        return CGRect(
            x: originalRect.origin.x + CGFloat(originX),
            y: originalRect.maxY - CGFloat(maxScaledY),
            width: CGFloat(abs(maxScaledX - originX)),
            height: CGFloat(abs(maxScaledY - originY))
        ).intersection(originalRect)
    }
}
