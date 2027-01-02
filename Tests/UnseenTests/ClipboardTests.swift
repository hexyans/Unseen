import AppKit
import Testing
@testable import Unseen

@MainActor
struct ClipboardTests {
    private final class Destination: ClipboardDestination {
        var changeCount = 7
        var contents: [NSPasteboardWriting] = ["previous" as NSString]
        var acceptsWrites = true

        func clearContents() -> Int {
            changeCount += 1
            contents = []
            return changeCount
        }

        func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
            guard acceptsWrites else { return false }
            contents = objects
            changeCount += 1
            return true
        }
    }

    private final class Source: ClipboardReading {
        var changeCount = 0
        var reads = 0
        var whileReading: (() -> Void)?
        private var item = NSPasteboardItem()
        var pasteboardItems: [NSPasteboardItem]? {
            reads += 1
            return [item]
        }
        func copy(_ text: String, marker: String? = nil) throws {
            changeCount += 1
            item = NSPasteboardItem()
            try #require(item.setString(text, forType: .string))
            if let marker { try #require(item.setString("", forType: .init(marker))) }
        }
        func attachFileURL(_ url: URL) throws {
            try #require(item.setString(url.absoluteString, forType: .fileURL))
        }
        func string(forType type: NSPasteboard.PasteboardType) -> String? {
            let value = item.string(forType: type)
            whileReading?()
            return value
        }
        func data(forType type: NSPasteboard.PasteboardType) -> Data? { nil }
        func readFileURLs() -> [URL] { [] }
    }

    @Test func switchingAppsBetweenPollsHonorsTheSourceOfTheRevision() throws {
        let suite = "UnseenTests.source.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults).clipboard
        let ignored: PasteboardMonitor.Source = ("Private", "sample.private")
        let allowed: PasteboardMonitor.Source = ("Editor", "sample.editor")
        let other: PasteboardMonitor.Source = ("Notes", "sample.notes")
        let managerID = try #require(AppSettings.knownPasswordManagers.first)
        let manager: PasteboardMonitor.Source = ("Manager", managerID)
        let own: PasteboardMonitor.Source = ("Self", Bundle.main.bundleIdentifier)
        settings.ignoredBundleIDs = ["sample.private"]
        settings.ignorePasswordManagers = true
        settings.ignoreConcealed = true
        let board = Source()
        var active = ignored
        let monitor = PasteboardMonitor(settings: settings, pasteboard: board, frontmost: { active })
        var captures: [ClipPayload] = []
        monitor.onCapture = { captures.append($0) }
        monitor.fallbackSource = { ignored }
        monitor.start()
        defer { monitor.stop() }
        func switchTo(_ next: PasteboardMonitor.Source) {
            monitor.didDeactivate(active)
            active = next
            monitor.didActivate(active)
        }
        try board.copy("skip")
        switchTo(allowed)
        switchTo(other)
        monitor.tick()
        #expect(captures.isEmpty && board.reads == 0)
        try board.copy("first")
        switchTo(ignored)
        monitor.tick()
        monitor.tick()
        #expect(captures.map(\.text) == ["first"])
        #expect(captures.last?.bundleID == other.bundleID && captures.last?.sourceApp == other.name)
        switchTo(manager)
        try board.copy("manager")
        switchTo(allowed)
        monitor.tick()
        switchTo(own)
        try board.copy("fallback")
        switchTo(other)
        monitor.tick()
        #expect(captures.map(\.text) == ["first"])
        try board.copy("replaced")
        switchTo(allowed)
        try board.copy("second")
        monitor.tick()
        #expect(captures.map(\.text) == ["first", "second"])
        #expect(captures.last?.bundleID == allowed.bundleID)
        try board.copy("self-write")
        monitor.syncChangeCount(board.changeCount)
        switchTo(other)
        monitor.tick()
        // A modern NSPasteboardItem can only declare UTI-compatible markers.
        let marker = "org.nspasteboard.ConcealedType"
        try board.copy("concealed", marker: marker)
        switchTo(allowed)
        monitor.tick()
        #expect(captures.map(\.text) == ["first", "second"])
        try board.copy("reading")
        board.whileReading = { [weak board] in try? board?.copy("replaced during read", marker: marker) }
        monitor.tick()
        board.whileReading = nil
        monitor.tick()
        #expect(captures.map(\.text) == ["first", "second"])

        let file = URL(fileURLWithPath: "/sample/Example file.png")
        try board.copy("file and text")
        try board.attachFileURL(file)
        switchTo(other)
        monitor.restart()
        monitor.tick()
        #expect(captures.last?.fileURLs == [file.path] && captures.last?.kind == .mixed)
        #expect(captures.last?.bundleID == allowed.bundleID)

        // Re-check settings when reading an already attributed revision.
        try board.copy("newly excluded")
        switchTo(allowed)
        settings.ignoredBundleIDs.insert("sample.notes")
        monitor.tick()
        #expect(captures.count == 3)
    }

    @Test func outOfOrderNotificationsNeverRelabelAnExcludedCopy() throws {
        let suite = "UnseenTests.boundary.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults).clipboard
        let ignored: PasteboardMonitor.Source = ("Private", "sample.private")
        let allowed: PasteboardMonitor.Source = ("Editor", "sample.editor")
        settings.ignoredBundleIDs = ["sample.private"]
        let board = Source()
        var active = allowed
        let monitor = PasteboardMonitor(settings: settings, pasteboard: board, frontmost: { active })
        var accepted: [String] = []
        monitor.onCapture = { accepted.append($0.text ?? "") }
        monitor.start()
        defer { monitor.stop() }

        active = ignored
        monitor.didActivate(active)
        try board.copy("after activation")
        monitor.didDeactivate(allowed) // late notification for the previous app
        monitor.tick()
        #expect(accepted.isEmpty)
        try board.copy("before timer")
        active = allowed
        monitor.tick() // timer arrives before the activation notification
        monitor.didActivate(allowed)
        #expect(accepted.isEmpty)
        // Both notifications are queued, but a new copy from the excluded
        // app is already available when the older deactivation arrives.
        active = ignored
        try board.copy("new app already copied")
        monitor.didDeactivate(allowed)
        monitor.didActivate(active)
        monitor.tick()
        #expect(accepted.isEmpty)
        active = allowed
        monitor.didActivate(active)
        // Some short-lived apps may be observed only on deactivation.
        try board.copy("missing activation")
        monitor.didDeactivate(ignored)
        monitor.didActivate(allowed)
        monitor.tick()
        #expect(accepted.isEmpty && board.reads == 0)
        try board.copy("ok")
        monitor.tick()
        #expect(accepted == ["ok"])
        monitor.stop()
        try board.copy("paused")
        monitor.didDeactivate(allowed)
        monitor.tick()
        monitor.start()
        monitor.tick()
        #expect(accepted == ["ok"])
        try board.copy("after resume")
        monitor.didDeactivate(allowed)
        active = ignored
        monitor.didActivate(active)
        monitor.restart()
        monitor.tick()
        #expect(accepted == ["ok", "after resume"])
    }

    @Test func delayedSwitchesAcrossAnExcludedAppDoNotPinTheFirstSource() throws {
        let suite = "UnseenTests.queued.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults).clipboard
        let editor: PasteboardMonitor.Source = ("Editor", "sample.editor")
        let notes: PasteboardMonitor.Source = ("Notes", "sample.notes")
        let ignored: PasteboardMonitor.Source = ("Private", "sample.private")
        settings.ignoredBundleIDs = ["sample.private"]
        for destination in [notes, editor] {
            let board = Source()
            var active = editor
            let monitor = PasteboardMonitor(settings: settings, pasteboard: board, frontmost: { active })
            var accepted: [String] = []
            monitor.onCapture = { accepted.append($0.text ?? "") }
            monitor.start()
            defer { monitor.stop() }
            // The process is busy during both switches. By the time it
            // receives the first notification, the last app is active.
            for interleaved in [false, true] {
                active = editor
                monitor.didActivate(editor)
                active = ignored
                try board.copy("during switch")
                active = destination
                monitor.didDeactivate(editor)
                if interleaved {
                    monitor.tick()
                    #expect(accepted.isEmpty && board.reads == 0)
                }
                monitor.didActivate(ignored)
                monitor.didDeactivate(ignored)
                monitor.didActivate(destination)
                monitor.tick()
                #expect(accepted.isEmpty && board.reads == 0)
            }
            // A copy may arrive just after the first deactivation too.
            monitor.didDeactivate(destination)
            active = ignored
            try board.copy("new change between notices")
            active = destination
            monitor.tick()
            #expect(accepted.isEmpty && board.reads == 0)
            monitor.didActivate(ignored)
            monitor.didDeactivate(ignored)
            monitor.didActivate(destination)
            monitor.tick()
            #expect(accepted.isEmpty && board.reads == 0)
            // The board can advance after a poll with no new revision.
            // A timeout must not turn the newer change into a trusted one.
            monitor.didDeactivate(destination)
            active = ignored
            monitor.tick()
            try board.copy("changed while waiting")
            active = destination
            monitor.tick()
            monitor.didActivate(ignored)
            monitor.didDeactivate(ignored)
            monitor.didActivate(destination)
            monitor.tick()
            #expect(accepted.isEmpty && board.reads == 0)

            try board.copy("missing activation during switch")
            monitor.didDeactivate(destination)
            monitor.didDeactivate(ignored)
            monitor.didActivate(destination)
            monitor.tick()
            #expect(accepted.isEmpty && board.reads == 0)
            try board.copy("next")
            monitor.tick()
            #expect(accepted == ["next"])

            // With timely events a known allowed copy survives both
            // switches, including an intervening excluded app.
            try board.copy("known")
            monitor.didDeactivate(destination)
            monitor.tick()
            #expect(accepted == ["next"] && board.reads == 1)
            active = ignored
            monitor.didActivate(ignored)
            monitor.didDeactivate(ignored)
            active = editor
            monitor.didActivate(editor)
            monitor.tick()
            #expect(accepted == ["next", "known"])

            // A missing notification must neither expose the pending
            // revision nor leave later copies permanently blocked.
            try board.copy("unconfirmed")
            monitor.didDeactivate(editor)
            active = destination
            monitor.tick()
            monitor.tick()
            monitor.tick()
            #expect(accepted == ["next", "known"] && board.reads == 2)
            try board.copy("after timeout")
            monitor.tick()
            #expect(accepted == ["next", "known", "after timeout"])
        }
    }

    @Test func emptyOrUnreadablePayloadDoesNotClearClipboard() {
        let board = Destination()
        let missing = ClipPayload(kind: .image, fileURLs: [])
        let invalid = ClipPayload(kind: .image, imagePNG: Data([0, 1, 2]), fileURLs: [])
        let empty = ClipPayload(kind: .mixed, text: "", fileURLs: [""])
        for payload in [missing, invalid, empty] {
            #expect(PasteboardWriter.write(payload, to: board) == nil)
            #expect(board.changeCount == 7)
            #expect(board.contents.first as? String == "previous")
        }
    }

    @Test func rejectedWriteHasNoRevisionForAutomaticPaste() {
        let board = Destination()
        board.acceptsWrites = false
        let text = ClipPayload(kind: .text, text: "new", fileURLs: [])
        #expect(PasteboardWriter.write(text, to: board) == nil)
    }

    @Test func historyPreservesObjectPriorityAndReturnsTheWrittenRevision() throws {
        let board = Destination()
        var payload = ClipPayload(kind: .mixed, text: "text", fileURLs: ["/tmp/first", "/tmp/second"])
        #expect(PasteboardWriter.write(payload, to: board) == 9)
        #expect(board.contents.first as? String == "text")
        #expect(board.contents.compactMap { ($0 as? URL)?.path } == payload.fileURLs)

        payload.kind = .files
        let revision = try #require(PasteboardWriter.write(payload, to: board))
        #expect(revision == board.changeCount)
        #expect(board.contents.last as? String == "text")
        #expect(board.contents.compactMap { ($0 as? URL)?.path } == payload.fileURLs)
    }

    @Test func monitorThumbnailDelegatesToImageIOAndRejectsInvalidData() throws {
        func makePNG(width: Int, height: Int) throws -> Data {
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            let data = Data(pixels)
            let provider = try #require(CGDataProvider(data: data as CFData))
            let image = try #require(CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            ))
            pixels.removeAll()
            return try #require(ImageEncoding.pngData(from: image))
        }
        let small = try makePNG(width: 64, height: 32)
        #expect(PasteboardMonitor.thumbnail(from: small, maxPixel: 160) == small)
        let large = try makePNG(width: 320, height: 160)
        let thumb = try #require(PasteboardMonitor.thumbnail(from: large, maxPixel: 160))
        let rep = try #require(NSBitmapImageRep(data: thumb))
        #expect(rep.pixelsWide == 160 && rep.pixelsHigh == 80)
        #expect(PasteboardMonitor.thumbnail(from: Data([1, 2, 3]), maxPixel: 160) == nil)
    }

    @Test func asyncIngestPreservesOrderAndNeverRevertsClearHistory() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.ingest.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        var errors: [String] = []
        let store = ClipboardStore(directory: root, settings: settings.clipboard) { errors.append($0) }

        store.ingest(ClipPayload(kind: .text, text: "one", fileURLs: []))
        store.ingest(ClipPayload(kind: .text, text: "two", fileURLs: []))
        await store.waitForPendingIngests()
        #expect(errors.isEmpty)
        #expect(Set(store.items.compactMap(\.text)) == ["one", "two"])

        // Enqueue an async write and immediately clear synchronously.
        store.ingest(ClipPayload(kind: .text, text: "stale", fileURLs: []))
        store.clearHistory(keepingPinned: false)
        await store.waitForPendingIngests()
        #expect(errors.isEmpty)
        // Either the clear ran after the ingest (0 items) or before it (only "stale");
        // in neither case may the pre-clear rows "one"/"two" reappear.
        let texts = Set(store.items.compactMap(\.text))
        #expect(texts.isDisjoint(with: ["one", "two"]))
    }
}
