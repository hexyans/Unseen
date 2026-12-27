import AppKit
import Foundation

/// Tests supply a memory-only source, including a provider that changes
/// revision while text is being read.
@MainActor
protocol ClipboardReading: AnyObject {
    var changeCount: Int { get }
    var pasteboardItems: [NSPasteboardItem]? { get }
    func string(forType type: NSPasteboard.PasteboardType) -> String?
    func data(forType type: NSPasteboard.PasteboardType) -> Data?
    func readFileURLs() -> [URL]
}

extension NSPasteboard: ClipboardReading {
    func readFileURLs() -> [URL] {
        readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}

/// Polls `NSPasteboard.general.changeCount` and hands new content to a delegate.
///
/// macOS has no pasteboard-change notification, so polling is the only supported
/// approach for a non-jailbroken app. At the default 0.4s interval the cost is
/// negligible (one integer read on the main run loop).
@MainActor
final class PasteboardMonitor: NSObject {
    typealias Source = (name: String?, bundleID: String?)

    private let pasteboard: any ClipboardReading
    private let frontmost: () -> Source
    private var timer: Timer?
    private var lastChangeCount: Int
    private enum SwitchState { case settled, awaitingActivation, deferred }
    private var switchState = SwitchState.settled
    private var activeSource: Source?
    private var pending: (revision: Int, source: Source)?

    private let settings: ClipboardPreferences

    /// Called for every new, non-ignored pasteboard payload.
    var onCapture: ((ClipPayload) -> Void)?

    /// Supplies (name, bundleID) to attribute a capture to when our own app is
    /// frontmost, e.g. while the history panel is open.
    var fallbackSource: (() -> Source)?

    init(settings: ClipboardPreferences, pasteboard: any ClipboardReading = NSPasteboard.general,
         frontmost: @escaping () -> Source = {
             let app = NSWorkspace.shared.frontmostApplication
             return (app?.localizedName, app?.bundleIdentifier)
         }) {
        self.settings = settings
        self.pasteboard = pasteboard
        self.frontmost = frontmost
        self.lastChangeCount = pasteboard.changeCount
        super.init()
    }

    var isRunning: Bool { timer != nil }

    func start() {
        if !isRunning {
            // Do not ingest copies made while monitoring was stopped.
            syncChangeCount()
            activeSource = resolved(frontmost())
        }
        timer?.invalidate()
        let timer = Timer(
            timeInterval: max(0.1, settings.pollInterval),
            target: self,
            selector: #selector(tick),
            userInfo: nil,
            repeats: true
        )
        // .common keeps polling alive while menus / resizing are tracking events.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pending = nil
        activeSource = nil
        switchState = .settled
    }

    func restart() {
        guard isRunning else { return }
        start()
    }

    /// Mark the current pasteboard state as "already seen" so our own writes
    /// are not captured as a fresh user copy.
    func syncChangeCount(_ writtenRevision: Int? = nil) {
        lastChangeCount = writtenRevision ?? pasteboard.changeCount
        if pending?.revision == lastChangeCount { pending = nil }
    }

    private func resolved(_ source: Source) -> Source {
        if source.bundleID == Bundle.main.bundleIdentifier, let fallbackSource { return fallbackSource() }
        return source
    }

    private func ignores(_ source: Source) -> Bool {
        guard let id = source.bundleID else { return false }
        return settings.effectiveIgnores.contains(id)
    }

    /// Remember only the change count and source. Do not read clipboard data
    /// during a switch, or overwrite a revision on a second rapid switch.
    func didDeactivate(_ source: Source) {
        guard isRunning else { return }
        let outgoing = resolved(source)
        if activeSource?.bundleID == outgoing.bundleID { switchState = .awaitingActivation }
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        if pending?.revision == count {
            // A missing activation can make an older deactivation look
            // like the source of a copy from a short-lived excluded app.
            if ignores(outgoing), activeSource?.bundleID != outgoing.bundleID {
                syncChangeCount(count)
            }
            return
        }
        // Notifications may be delayed. The incoming app could already have
        // copied, or the outgoing app may not have sent an activation.
        if ignores(outgoing) || ignores(resolved(frontmost())) {
            syncChangeCount(count)
        } else if activeSource?.bundleID == outgoing.bundleID {
            pending = (count, outgoing)
        }
    }

    func didActivate(_ source: Source) {
        guard isRunning else { return }
        let incoming = resolved(source)
        let count = pasteboard.changeCount
        // Several switches may have queued up together. If we have
        // already left an excluded app, the earlier attribution is unsafe.
        let caughtUp = resolved(frontmost()).bundleID == incoming.bundleID
        switchState = caughtUp ? .settled : .awaitingActivation
        if !caughtUp, pending?.revision == count, ignores(incoming) {
            syncChangeCount(count)
        }
        updateSource(incoming, at: count)
    }

    private func updateSource(_ incoming: Source, at revision: Int) {
        // An activation or a timer can arrive before the deactivation. If
        // attribution is ambiguous, do not cross an exclusion boundary.
        if revision != lastChangeCount, pending?.revision != revision,
           let previous = activeSource, previous.bundleID != incoming.bundleID,
           ignores(previous) || ignores(incoming) {
            syncChangeCount(revision)
        }
        activeSource = incoming
    }

    @objc func tick() {
        guard isRunning else { return }
        let count = pasteboard.changeCount
        // A timer can run between a deactivation and a queued activation.
        // Wait one poll for attribution. If no activation arrives, drop the
        // ambiguous revision without blocking subsequent copies.
        switch switchState {
        case .awaitingActivation:
            switchState = .deferred
            return
        case .deferred:
            // A newer revision can be just as ambiguous as the first one.
            switchState = .settled
            pending = nil
            syncChangeCount(count)
            activeSource = resolved(frontmost())
            return
        case .settled:
            break
        }
        guard count != lastChangeCount else { return }
        let current = resolved(frontmost())
        updateSource(current, at: count)
        guard count != lastChangeCount else { return }
        let source = pending.flatMap { $0.revision == count ? $0.source : nil } ?? current
        pending = nil
        lastChangeCount = count
        guard !ignores(source) else { return }
        capture(from: pasteboard, revision: count, source: source)
    }

    private func capture(from pasteboard: any ClipboardReading, revision: Int, source: Source) {
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return }

        let declaredTypes = Set(items.flatMap { $0.types.map(\.rawValue) })
        if settings.ignoreConcealed, !declaredTypes.isDisjoint(with: AppSettings.concealedTypeMarkers) {
            return
        }

        var payload = ClipPayload(
            kind: .text,
            text: nil,
            imagePNG: nil,
            thumbnailPNG: nil,
            fileURLs: [],
            sourceApp: source.name,
            bundleID: source.bundleID
        )

        // File URLs: the whole pasteboard is one logical clip (multi-file copy).
        if declaredTypes.contains(NSPasteboard.PasteboardType.fileURL.rawValue) {
            let readObjects = pasteboard.readFileURLs()
            let perItem = items.compactMap { item -> String? in
                guard let raw = item.string(forType: .fileURL), let url = URL(string: raw),
                      url.isFileURL, !url.path.isEmpty else { return nil }
                return url.path
            }
            DebugLog.log("file-url branch readObjects=\(readObjects.count) perItem=\(perItem.count)")
            // `readObjects` can under-report for pasteboards written by other
            // processes, so fall back to walking the items ourselves.
            payload.fileURLs = readObjects.count >= perItem.count
                ? readObjects.map(\.path)
                : perItem
        }

        // Image data.
        if settings.captureImages,
           let imageData = Self.imageData(from: items, pasteboard: pasteboard),
           imageData.count <= settings.maxImageBytes {
            payload.imagePNG = imageData
            payload.thumbnailPNG = Self.thumbnail(from: imageData, maxPixel: 160)
        }

        // Plain text.
        if declaredTypes.contains(NSPasteboard.PasteboardType.string.rawValue) {
            payload.text = pasteboard.string(forType: .string)
        }

        // Lazy pasteboard providers may finish after a newer copy has arrived.
        // Let the next tick capture that revision with its own privacy markers.
        guard pasteboard.changeCount == revision else { return }
        guard !payload.isEmpty else {
            DebugLog.log("capture skipped (empty) types=\(declaredTypes.sorted())")
            return
        }
        payload.kind = Self.classify(payload, declaredTypes: declaredTypes)
        DebugLog.log("capture items=\(items.count) kind=\(payload.kind.rawValue) files=\(payload.fileURLs.count) image=\(payload.imagePNG?.count ?? 0) text=\((payload.text ?? "").count)")
        onCapture?(payload)
    }

    // MARK: - Helpers

    private static func classify(_ payload: ClipPayload, declaredTypes: Set<String>) -> ClipKind {
        let hasFiles = !payload.fileURLs.isEmpty
        let hasImage = payload.imagePNG != nil
        let hasText = !(payload.text ?? "").isEmpty

        let kinds = [hasFiles, hasImage, hasText].filter { $0 }.count
        if kinds > 1 { return .mixed }
        if hasFiles { return .files }
        if hasImage { return .image }
        if hasText {
            let richMarkers: Set<String> = [
                NSPasteboard.PasteboardType.rtf.rawValue,
                NSPasteboard.PasteboardType.rtfd.rawValue,
                NSPasteboard.PasteboardType.html.rawValue
            ]
            return declaredTypes.isDisjoint(with: richMarkers) ? .text : .richText
        }
        return .text
    }

    /// Prefer PNG; fall back to converting whatever image representation exists.
    private static func imageData(
        from items: [NSPasteboardItem],
        pasteboard: any ClipboardReading
    ) -> Data? {
        for item in items {
            if let png = item.data(forType: .png) { return png }
        }
        if let png = pasteboard.data(forType: .png) { return png }

        let candidates: [NSPasteboard.PasteboardType] = [.tiff, .init("public.jpeg")]
        for item in items {
            for type in candidates {
                if let data = item.data(forType: type), let converted = pngData(from: data) {
                    return converted
                }
            }
        }
        return nil
    }

    private static func pngData(from data: Data) -> Data? {
        guard let rep = NSBitmapImageRep(data: data) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// Down-sample a PNG to a list-row thumbnail.
    ///
    /// `internal` rather than `private`: 相册's folder import writes its own
    /// history row and must produce the same thumbnail the clipboard path does,
    /// so list rows never differ depending on how the image arrived.
    static func thumbnail(from png: Data, maxPixel: CGFloat) -> Data? {
        guard let image = NSImage(data: png) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        // Small images are already cheap: re-encoding would only inflate them.
        if max(size.width, size.height) <= maxPixel { return png }

        let scale = min(maxPixel / size.width, maxPixel / size.height)
        let target = NSSize(width: max(1, size.width * scale), height: max(1, size.height * scale))

        let thumbnail = NSImage(size: target)
        thumbnail.lockFocus()
        image.draw(
            in: NSRect(origin: .zero, size: target),
            from: NSRect(origin: .zero, size: size),
            operation: .copy,
            fraction: 1
        )
        thumbnail.unlockFocus()

        guard let tiff = thumbnail.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
