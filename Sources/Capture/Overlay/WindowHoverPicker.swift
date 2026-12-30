import AppKit

/// One screen's window stack, expressed in overlay coordinates. Reading the
/// list is synchronous and does not need AppKit's event thread.
struct OverlayWindowStack: Sendable {
    let candidates: [WindowCandidate]
    var selectedWindows: [WindowCandidate] = []

    static func read(screenFrame: CGRect, primaryHeight: CGFloat, selectedIDs: Set<CGWindowID> = []) -> Self? {
        guard let raw = WindowList.read() else { return nil }
        return decode(raw, screenFrame: screenFrame, primaryHeight: primaryHeight, selectedIDs: selectedIDs)
    }

    static func decode(_ raw: [[String: Any]], screenFrame: CGRect, primaryHeight: CGFloat,
                       selectedIDs: Set<CGWindowID>) -> Self {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let pickCandidates = WindowList.candidates(
            from: raw, primaryMaxY: primaryHeight, ownPID: ownPID, overlayScreen: screenFrame
        )
        // Reuse this read for Shift targets on every display. Hover only
        // needs the local stack and never scans the list a second time.
        guard !selectedIDs.isEmpty else { return Self(candidates: pickCandidates) }
        let selected = raw.filter { row in
            guard let id = row[kCGWindowNumber as String] as? NSNumber else { return false }
            return selectedIDs.contains(id.uint32Value) && row[kCGWindowOwnerPID as String] is NSNumber
                && row[kCGWindowLayer as String] is NSNumber
        }
        return Self(candidates: pickCandidates, selectedWindows: WindowList.candidates(
            from: selected, primaryMaxY: primaryHeight, ownPID: ownPID
        ))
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
    private let measure: (@Sendable (WindowCandidate) async -> WindowContentProbe)?
    private let clock: @Sendable () -> TimeInterval
    private var stack: OverlayWindowStack?
    private var screen: (frame: CGRect, primaryHeight: CGFloat)?
    private var readAt: TimeInterval = -.infinity
    private var probes: [Int: WindowContentProbe] = [:]
    private var latestRequest: UInt64 = 0

    init(read: @escaping @Sendable (CGRect, CGFloat) -> OverlayWindowStack? = {
             OverlayWindowStack.read(screenFrame: $0, primaryHeight: $1)
         },
         measure: (@Sendable (WindowCandidate) async -> WindowContentProbe)? = nil,
         clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.read = read
        self.measure = measure
        self.clock = clock
    }

    func pick(at point: CGPoint, screenFrame: CGRect, primaryHeight: CGFloat,
              ownWindows: Set<Int>, refreshing: Bool = false,
              minimumReadAt: TimeInterval = -.infinity) async -> Result? {
        guard !Task.isCancelled else { return nil }
        // A new pick can enter this actor while a previous measurement is
        // suspended, even within the same quarter-second stack snapshot.
        latestRequest &+= 1
        let request = latestRequest
        let now = clock()
        if refreshing || readAt < minimumReadAt || now - readAt >= 0.25 ||
            screen?.frame != screenFrame || screen?.primaryHeight != primaryHeight {
            let fresh = read(screenFrame, primaryHeight)
            guard !Task.isCancelled else { return nil }
            readAt = now
            stack = fresh
            screen = (screenFrame, primaryHeight)
            probes.removeAll(keepingCapacity: true)
        }
        guard let stack else { return nil }
        let measure = self.measure ?? ScreenCapture.WindowProbe().measure
        let search = WindowPicker.Search(at: point, candidates: stack.candidates,
                                         ownPID: ProcessInfo.processInfo.processIdentifier,
                                         ownCapturableWindowNumbers: ownWindows, screenHeight: screenFrame.height)
        let result = await search.resolve { candidate in
            guard request == latestRequest else { return .unavailable }
            if let measured = probes[candidate.windowNumber] { return measured }
            let measured = await measure(candidate)
            if request == latestRequest, !Task.isCancelled {
                probes[candidate.windowNumber] = measured
            }
            return measured
        }
        guard let result, request == latestRequest, !Task.isCancelled else { return nil }
        return Result(stack: stack, readAt: readAt, target: result.pick)
    }
}
