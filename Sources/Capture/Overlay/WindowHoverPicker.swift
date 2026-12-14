import AppKit

/// One screen's window stack, expressed in overlay coordinates. Reading and
/// measuring windows only needs Core Graphics; neither operation needs AppKit's event thread.
struct OverlayWindowStack: Sendable {
    let candidates: [WindowCandidate]
    let visibleIDs: Set<CGWindowID>

    static func read(screenFrame: CGRect, primaryHeight: CGFloat) -> Self? {
        guard let raw = WindowList.read() else { return nil }
        let pickCandidates = WindowList.candidates(
            from: raw, primaryMaxY: primaryHeight,
            ownPID: ProcessInfo.processInfo.processIdentifier, overlayScreen: screenFrame
        )
        // Visibility is global, even for windows outside the current display.
        let ids = raw.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        return Self(candidates: pickCandidates, visibleIDs: Set(ids))
    }
}

/// A layered window's reported frame can cover the entire display (e.g. the
/// Dock). Its actual visible content requires measuring a bitmap. Keep those
/// measurements and the WindowServer list off the pointer's drawing path.
actor WindowHoverPicker {
    struct Result: Sendable {
        let stack: OverlayWindowStack
        let readAt: TimeInterval
        let target: WindowPick?
    }

    private let read: @Sendable (CGRect, CGFloat) -> OverlayWindowStack?
    private let measure: @Sendable (WindowCandidate) -> WindowContentProbe
    private let clock: @Sendable () -> TimeInterval
    private var stack: OverlayWindowStack?
    private var readAt: TimeInterval = -.infinity
    private var probes: [Int: WindowContentProbe] = [:]

    init(read: @escaping @Sendable (CGRect, CGFloat) -> OverlayWindowStack? = OverlayWindowStack.read,
         measure: @escaping @Sendable (WindowCandidate) -> WindowContentProbe = ScreenCapture.measureWindowContent,
         clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.read = read
        self.measure = measure
        self.clock = clock
    }

    func pick(at point: CGPoint, screenFrame: CGRect, primaryHeight: CGFloat,
              ownWindows: Set<Int>) -> Result? {
        guard !Task.isCancelled else { return nil }
        let now = clock()
        if now - readAt >= 0.25 {
            readAt = now
            stack = read(screenFrame, primaryHeight)
            probes.removeAll(keepingCapacity: true)
        }
        guard let stack else { return nil }
        let result = WindowPicker.pick(at: point, candidates: stack.candidates,
                                       ownPID: ProcessInfo.processInfo.processIdentifier,
                                       ownCapturableWindowNumbers: ownWindows, screenHeight: screenFrame.height) { candidate in
            if let measured = probes[candidate.windowNumber] { return measured }
            let measured = measure(candidate)
            probes[candidate.windowNumber] = measured
            return measured
        }
        return Result(stack: stack, readAt: readAt, target: result.pick)
    }
}
