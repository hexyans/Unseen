import AppKit
import CoreGraphics

/// All display panels share this ordered set. Frames stay in global AppKit
/// points even when the selected window extends past the display clicked.
@MainActor
final class MultiWindowSelection {
    struct Entry {
        let id: CGWindowID
        let frame: CGRect
        let ownerPID: pid_t
        let layer: Int

        var identity: WindowIdentity { WindowIdentity(id: id, ownerPID: ownerPID) }
    }

    let picks = WindowPickQueue()
    private(set) var windows: [Entry] = []
    private(set) var invalidations: UInt64 = 0
    var onChange: (() -> Void)?

    func invalidatePendingConfirmation() {
        invalidations &+= 1
    }

    @discardableResult
    func remove(_ id: CGWindowID) -> Bool {
        guard let index = windows.firstIndex(where: { $0.id == id }) else { return false }
        windows.remove(at: index)
        onChange?()
        return true
    }

    @discardableResult
    func toggle(_ id: CGWindowID, frame: CGRect, ownerPID: pid_t = 0, layer: Int = 0) -> Bool {
        if remove(id) { return false }
        windows.append(Entry(id: id, frame: frame, ownerPID: ownerPID, layer: layer))
        onChange?()
        return true
    }

    func clear() {
        guard !windows.isEmpty else { return }
        windows.removeAll()
        onChange?()
    }

    /// Preserve surviving picks, but a queued key must never confirm a partial
    /// set. Explicit Shift toggles do not invalidate the pending confirmation.
    func keepMatching(_ candidates: [WindowCandidate], on screen: CGRect? = nil) {
        let before = windows.count
        windows.removeAll { selected in
            if let screen, !screen.intersects(selected.frame) { return false }
            return !candidates.contains { candidate in
                candidate.windowNumber == Int(selected.id) && candidate.ownerPID == selected.ownerPID
                    && candidate.layer == selected.layer
                    && candidate.bounds.offsetBy(dx: screen?.minX ?? 0, dy: screen?.minY ?? 0) == selected.frame
            }
        }
        guard before != windows.count else { return }
        invalidatePendingConfirmation()
        onChange?()
    }
}

/// All panels share the order of Shift presses and the confirmation that
/// follows them. Most clicks need no bitmap and complete in the same event.
@MainActor
final class WindowPickQueue {
    enum Intent: Equatable {
        case shift
        case selection(ObjectIdentifier, CGPoint)
        case confirmation(ObjectIdentifier)
    }
    typealias Measure = @MainActor (WindowCandidate) async -> WindowContentProbe
    enum Request {
        case ready(WindowPickOutcome)
        case search(WindowPicker.Search, CGRect, Measure)
    }
    private(set) var intent: Intent? {
        didSet {
            recordingCandidate = .null
            recordingPath = .null
        }
    }
    private var recordingCandidate = CGRect.null
    private var recordingPath = CGRect.null
    private(set) var task: Task<Void, Never>?
    private var events: ArraySlice<(dragPanel: ObjectIdentifier?, resume: () -> Void)> = []
    private struct Pointer {
        weak var panel: CaptureOverlayView?
        var point: CGPoint?
    }
    private var pointers: [ObjectIdentifier: Pointer] = [:]
    // A delayed probe must not retain an unbounded stream of native events.
    // We cannot skip drag samples without changing Option snapping or painting.
    private static let eventLimit = 1024

    final class RecordingMotion {
        // The window and toolbar are unknown until the probe finishes.
        // A sampled diagonal can skip the gap between them, so replay
        // exact samples without testing the unsampled line or its corners.
        private struct Run {
            let start: CGPoint
            var step = CGVector.zero
            var count = 1

            func point(at index: Int) -> CGPoint {
                if index == 0 { return start }
                return CGPoint(x: start.x + CGFloat(index) * step.dx, y: start.y + CGFloat(index) * step.dy)
            }

            mutating func extend(to point: CGPoint) -> Bool {
                if count == 1 {
                    step = CGVector(dx: point.x - start.x, dy: point.y - start.y)
                }
                // Bound the replay cost as well as storage. Fractional steps
                // may share a run only when they reproduce each point exactly.
                guard count < 64, self.point(at: count) == point else { return false }
                count += 1
                return true
            }
        }

        private struct Cell: Hashable { let x, y: CGFloat }
        private var runs: [Run] = []
        private var cells: [Cell: [CGRect]] = [:]
        private var side: CGFloat = 1
        private(set) var latest: CGPoint?
        var count: Int { runs.count + cells.values.reduce(0) { $0 + $1.count } }

        func append(_ point: CGPoint) {
            guard point != latest, point.x.isFinite, point.y.isFinite else { return }
            latest = point
            if !runs.isEmpty, runs[runs.count - 1].extend(to: point) { return }
            if runs.count == 96 { compact() }
            runs.append(Run(start: point))
        }

        private func compact() {
            // Keep both ends exact. Fold unrelated point pairs into the
            // spatial grid before retiring longer runs.
            let index = runs.dropFirst(16).dropLast(16).firstIndex { $0.count <= 2 } ?? 16
            let run = runs.remove(at: index)
            for i in 0..<run.count { include(CGRect(origin: run.point(at: i), size: .zero)) }
            while cells.count > 64 {
                side *= 2
                let prior = cells.values
                cells = [:]
                for group in prior { for box in group { include(box) } }
            }
        }

        // Keep two boxes per cell for turns. Merge the pair that adds
        // the least area. This can conservatively disarm an ambiguous
        // path, but no real excursion is dropped.
        private func include(_ box: CGRect) {
            let key = Cell(x: (box.minX / side).rounded(.down), y: (box.minY / side).rounded(.down))
            guard let pair = cells[key], pair.count == 2 else {
                if cells[key]?.first != box { cells[key, default: []].append(box) }
                return
            }
            let a = pair[0].union(box), b = pair[1].union(box)
            if a == pair[0] || b == pair[1] { return }
            let both = pair[0].union(pair[1])
            func area(_ r: CGRect) -> CGFloat { r.width * r.height }
            let first = area(a) + area(pair[1]), second = area(b) + area(pair[0])
            if area(both) + area(box) < min(first, second) {
                cells[key] = [both, box]
            } else {
                cells[key] = first < second ? [a, pair[1]] : [pair[0], b]
            }
        }

        func allSatisfy(_ contains: (CGPoint, CGPoint?) -> Bool) -> Bool {
            for group in cells.values {
                for box in group where !contains(box.origin, CGPoint(x: box.maxX, y: box.maxY)) { return false }
            }
            return runs.allSatisfy { run in
                (0..<run.count).allSatisfy { contains(run.point(at: $0), nil) }
            }
        }
    }
    private var recordingMotion: RecordingMotion?
    var bufferedInputCountForTesting: Int { events.count + (recordingMotion?.count ?? 0) }

    func resolve(_ request: Request, for intent: Intent, completion: @escaping (WindowPickOutcome) -> Void) {
        switch request {
        case .ready(let result):
            completion(result)
        case .search(let search, let firstBounds, let measure):
            self.intent = intent
            recordingCandidate = firstBounds
            task = Task { [weak self] in
                let result = await search.resolve { candidate in
                    self?.recordingCandidate = candidate.bounds
                    return await measure(candidate)
                }
                guard let outcome = result, !Task.isCancelled, let self else { return }
                self.task = nil
                self.intent = nil
                self.recordingMotion = nil
                completion(outcome)
                while self.task == nil, let event = self.events.popFirst() { event.resume() }
                if self.events.isEmpty { self.events = [] }
                if self.task == nil, !self.pointers.isEmpty {
                    let latest = self.pointers.values
                    self.pointers = [:]
                    for pointer in latest { pointer.panel?.restorePointerAfterPick(at: pointer.point) }
                }
            }
        }
    }

    // Escape cannot wait for a measured crop. Keep the extents across
    // motion batches so a return to the origin never erases an excursion.
    func trackRecordingPointer(in panel: CaptureOverlayView, at point: CGPoint?) {
        guard case let .selection(owner, _) = intent, owner == ObjectIdentifier(panel) else { return }
        guard let point else { recordingPath = .infinite; return }
        recordingPath = recordingPath.union(CGRect(origin: point, size: .zero))
    }

    func canDisarmRecordingPick(in panel: CaptureOverlayView) -> Bool {
        // Even a short drag on the second press starts a new rectangle.
        guard case let .selection(owner, _) = intent, owner == ObjectIdentifier(panel),
              !events.contains(where: { $0.dragPanel == owner }) else { return false }
        if recordingPath.isNull { return true }
        // Until trimming is known, prefer dropping this click to exiting
        // the overlay if the current candidate could still be armed.
        let slop = CaptureOverlayView.armedLeaveSlop
        let frame = recordingCandidate.intersection(panel.bounds).insetBy(dx: -slop, dy: -slop)
        return frame.contains(recordingPath.origin)
            && frame.contains(CGPoint(x: recordingPath.maxX, y: recordingPath.maxY))
    }

    // A queued release still needs its original coordinates, but the live
    // pointer may already have left that panel for a different display.
    func track(_ panel: CaptureOverlayView, at point: CGPoint?, recording: Bool = false) {
        pointers[ObjectIdentifier(panel), default: Pointer(panel: panel)].point = point
        guard recording, let point, case let .selection(owner, _) = intent,
              owner == ObjectIdentifier(panel) else { return }
        // The measured frame and its controls are unknown until the pick
        // resolves. A trip outside and back must still disarm before Return.
        if recordingMotion == nil {
            let motion = RecordingMotion()
            enqueue(from: panel) { [weak panel] in panel?.checkRecordingArm(along: motion) }
            guard intent != nil else { return }
            recordingMotion = motion
        }
        recordingMotion?.append(point)
    }

    func forgetPointer(in panel: CaptureOverlayView) {
        pointers.removeValue(forKey: ObjectIdentifier(panel))
    }

    func nextIsDrag(from panel: CaptureOverlayView) -> Bool {
        events.first?.dragPanel == ObjectIdentifier(panel)
    }

    func enqueue(from panel: CaptureOverlayView, drag: Bool = false, _ resume: @escaping () -> Void) {
        guard events.count < Self.eventLimit else {
            cancel()
            panel.cancelBufferedGesture()
            return
        }
        // ArraySlice can retain popped closures while new presses keep the
        // shared queue alive across successive asynchronous searches.
        if events.startIndex >= Self.eventLimit { events = Array(events)[...] }
        // Motion after a key or press cannot change its outcome.
        recordingMotion = nil
        events.append((drag ? ObjectIdentifier(panel) : nil, resume))
    }

    // A rejected click invalidates its release and queued keys, but
    // subsequent pointer motion is still valid after the probe returns.
    func discardBufferedGesture() {
        recordingMotion = nil
        events = []
    }

    func cancel() {
        task?.cancel()
        task = nil
        intent = nil
        discardBufferedGesture()
        pointers.removeAll()
    }
}

/// A click-to-select set of windows, captured one by one and composited back
/// into a single image at the windows' real screen positions.
///
/// Composition is deliberately independent of ScreenCaptureKit: it takes already
/// captured images plus their AppKit (bottom-left, global) frames. That keeps
/// the coordinate mathematics testable, and means a future single-shot
/// `SCScreenshotManager` call could feed the same function.
enum MultiWindowComposer {
    struct Piece {
        let image: CGImage
        /// AppKit global frame, origin bottom-left.
        let frame: CGRect
    }

    /// Read exactly the confirmed set. A closed or inaccessible window fails
    /// the capture before a partial composite reaches the clipboard.
    @MainActor
    static func capture(
        _ selection: [MultiWindowSelection.Entry],
        readWindow: (MultiWindowSelection.Entry) async throws -> CapturedScreenshot
    ) async throws -> (shot: CapturedScreenshot, frame: CGRect) {
        guard let frame = boundingRect(of: selection.map(\.frame)) else { throw CaptureError.encodingFailed }
        var pieces: [Piece] = []
        var scale: CGFloat = 1
        for entry in selection {
            try Task.checkCancellation()
            let shot = try await readWindow(entry)
            try Task.checkCancellation()
            pieces.append(Piece(image: shot.image, frame: entry.frame))
            scale = max(scale, shot.scale)
        }
        guard let image = compose(pieces: pieces, scale: scale) else { throw CaptureError.encodingFailed }
        return (CapturedScreenshot(image: image, scale: scale), frame)
    }

    /// Outer bounding rectangle of every frame, in the same coordinate space.
    /// Returns `nil` for an empty list or non-finite frames.
    static func boundingRect(of frames: [CGRect]) -> CGRect? {
        guard !frames.isEmpty, frames.allSatisfy({
            $0.minX.isFinite && $0.minY.isFinite && $0.maxX.isFinite && $0.maxY.isFinite && !$0.isEmpty
        }) else { return nil }
        let union = frames.reduce(CGRect.null) { $0.union($1) }
        guard union.width.isFinite, union.height.isFinite, union.width >= 1, union.height >= 1 else { return nil }
        return union
    }

    /// Composite every piece into one bitmap.
    ///
    /// Pieces are drawn in array order, so a later (more recently clicked)
    /// window lands on top of an earlier one where they overlap. The output is
    /// sized by the **point** union × `scale`; each piece is stretched to its
    /// frame × scale, which keeps geometry correct if two displays have
    /// different backing scales.
    static func compose(pieces: [Piece], scale: CGFloat) -> CGImage? {
        guard !pieces.isEmpty,
              let union = boundingRect(of: pieces.map(\.frame)) else { return nil }

        guard scale.isFinite else { return nil }
        let safeScale = min(max(scale, 1), 4)
        let pixelWidth = (union.width * safeScale).rounded()
        let pixelHeight = (union.height * safeScale).rounded()
        guard pixelWidth <= 32_768, pixelHeight <= 32_768,
              pixelWidth * pixelHeight <= 96 * 1024 * 1024 else { return nil }
        let width = Int(pixelWidth)
        let height = Int(pixelHeight)

        // Keep the capture's own RGB space when possible; mixing Display P3
        // windows into a forced sRGB bitmap would shift their colours.
        let space = pieces.first?.image.colorSpace?.model == .rgb
            ? pieces.first!.image.colorSpace!
            : CGColorSpaceCreateDeviceRGB()

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .none

        for piece in pieces {
            let image = piece.image
            guard image.width > 0, image.height > 0 else { continue }

            // Round common boundaries once. Independent rounding of origins
            // and widths can leave a transparent column between touching windows.
            let left = ((piece.frame.minX - union.minX) * safeScale).rounded()
            let bottom = ((piece.frame.minY - union.minY) * safeScale).rounded()
            let right = ((piece.frame.maxX - union.minX) * safeScale).rounded()
            let top = ((piece.frame.maxY - union.minY) * safeScale).rounded()
            let rect = CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
            context.draw(image, in: rect)
        }

        return context.makeImage()
    }
}

/// Where the initial selection goes for the "preset size" mode.
///
/// Like every other rectangle in the capture pipeline these are AppKit points
/// (bottom-left origin), clamped so a preset larger than the display still
/// produces a valid selection instead of a negative origin.
enum PresetSelection {
    /// Size is entered in points. Only the target display knows the size of a pixel.
    static func rect(for size: CGSize, on screenFrame: CGRect, scale: CGFloat = 1) -> CGRect {
        guard !screenFrame.isEmpty else { return .zero }
        let pixel = SelectionBorderView.minimumSide(forScale: scale)
        func snap(_ points: CGFloat) -> CGFloat { (points / pixel).rounded() * pixel }
        let width = min(screenFrame.width, max(pixel, snap(size.width)))
        let height = min(screenFrame.height, max(pixel, snap(size.height)))
        let x = screenFrame.minX + snap((screenFrame.width - width) / 2)
        let y = screenFrame.minY + snap((screenFrame.height - height) / 2)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Screen placement for the scroll-capture HUD.
///
/// The HUD must never sit inside the captured rectangle: the capture excludes
/// this app's own windows, but a fully transparent hole in the long image is
/// still worse than a panel parked outside the region.
enum ScrollPanelPlacement {
    static func origin(
        panelSize: CGSize,
        region: CGRect,
        screenFrame: CGRect,
        gap: CGFloat = 12,
        margin: CGFloat = 10
    ) -> CGPoint {
        func clamp(_ point: CGPoint) -> CGPoint {
            CGPoint(
                x: min(
                    max(point.x, screenFrame.minX + margin),
                    max(screenFrame.minX + margin, screenFrame.maxX - panelSize.width - margin)
                ),
                y: min(
                    max(point.y, screenFrame.minY + margin),
                    max(screenFrame.minY + margin, screenFrame.maxY - panelSize.height - margin)
                )
            )
        }

        // Above the region first: it keeps the panel visually attached to the
        // captured area without covering it.
        if region.maxY + gap + panelSize.height <= screenFrame.maxY {
            return clamp(CGPoint(
                x: region.midX - panelSize.width / 2,
                y: region.maxY + gap
            ))
        }
        if region.minY - gap - panelSize.height >= screenFrame.minY {
            return clamp(CGPoint(
                x: region.midX - panelSize.width / 2,
                y: region.minY - gap - panelSize.height
            ))
        }
        if region.maxX + gap + panelSize.width <= screenFrame.maxX {
            return clamp(CGPoint(
                x: region.maxX + gap,
                y: region.midY - panelSize.height / 2
            ))
        }
        if region.minX - gap - panelSize.width >= screenFrame.minX {
            return clamp(CGPoint(
                x: region.minX - gap - panelSize.width,
                y: region.midY - panelSize.height / 2
            ))
        }

        // Region all but fills the screen: top-left is the least useful content
        // area for reading, so the panel goes there.
        return clamp(CGPoint(
            x: screenFrame.minX + margin,
            y: screenFrame.maxY - panelSize.height - margin
        ))
    }
}
