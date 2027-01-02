import Foundation
import Testing
import SQLite3
@testable import Unseen

struct HistoryTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func text(_ value: String) -> ClipPayload {
        ClipPayload(kind: .text, text: value, fileURLs: [])
    }

    @Test func insertAndRecopyPreserveIdentityAndPin() throws {
        let db = try Database(path: ":memory:")
        let first = ClipPayload(kind: .mixed, text: "你好", imagePNG: Data([1, 2, 3]),
                                thumbnailPNG: Data([4]), fileURLs: ["/tmp/a,b", "/tmp/空 格"],
                                sourceApp: "Example", bundleID: "test.example")
        let id = try db.upsert(payload: first, at: now)
        try db.setPinned(id: id, pinned: true)
        try db.bumpCopyCount(id: id)
        var second = first
        second.sourceApp = nil
        second.bundleID = nil
        second.thumbnailPNG = nil
        let later = now.addingTimeInterval(10)
        let repeated = try db.upsert(payload: second, at: later)
        #expect(repeated == id)
        #expect(try db.count() == 1)
        let row = try #require(try db.item(id: id))
        #expect(try db.fetch() == [row])
        #expect(row.pinned && row.copyCount == 2)
        #expect(row.createdAt == now && row.updatedAt == later)
        #expect(row.sourceApp == first.sourceApp && row.bundleID == first.bundleID)
        #expect(row.fileURLs == first.fileURLs && row.text == first.text)
        #expect(row.kind == .mixed && row.hasImage && row.byteCount == first.byteCount)
        #expect(try db.loadImage(id: id) == first.imagePNG)
        #expect(try db.loadImage(id: id, thumbnail: true) == first.thumbnailPNG)
        #expect(ClipFilter.image.matches(row) && ClipFilter.file.matches(row))
        #expect(!ClipFilter.text.matches(row))
    }

    @Test func retentionProtectsPinnedAndIncludesTheCutoff() throws {
        let db = try Database(path: ":memory:")
        let ids = try (0...4).map { day in
            try db.upsert(hash: String(day), payload: text("day \(day)"),
                          at: now.addingTimeInterval(-Double(day) * 86_400))
        }
        try db.setPinned(id: ids[4], pinned: true)
        let recent = try db.fetch(retentionDays: 2, now: now)
        #expect(recent.map(\.id) == [ids[4], ids[0], ids[1], ids[2]])
        try db.prune(olderThanDays: 0, now: now)
        #expect(try db.count() == 5)
        try db.prune(olderThanDays: 2, now: now)
        #expect(try db.fetch() == recent)
        try db.trim(maxItems: 1)
        #expect(try db.fetch().map(\.id) == [ids[4], ids[0]])
        try db.delete(ids: [])
        try db.clearAll(keepingPinned: true)
        #expect(try db.fetch().map(\.id) == [ids[4]])
        try db.clearAll(keepingPinned: false)
        #expect(try db.count() == 0)
        #expect(try db.item(id: ids[4]) == nil)
    }

    @Test func persistenceAndDailyCounts() throws {
        let directory = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("history.sqlite").path
        do {
            let db = try Database(path: path)
            try db.upsert(hash: "a", payload: text("a"), at: now)
            try db.upsert(hash: "b", payload: text("b"), at: now.addingTimeInterval(-1))
        }
        let db = try Database(path: path)
        let rows = try db.fetch()
        #expect(rows.compactMap(\.text) == ["a", "b"])
        #expect(try db.dailyCounts(days: 2, now: now).values.reduce(0, +) == 2)
        try db.delete(ids: rows.map(\.id))
        #expect(try db.count() == 0)
    }

    @Test func pasteChecksBothDestinationAndRevision() {
        #expect(PasteboardWriter.canFinishPaste(target: 42, frontmost: 42, written: 7, current: 7))
        #expect(!PasteboardWriter.canFinishPaste(target: 42, frontmost: nil, written: 7, current: 7))
        #expect(!PasteboardWriter.canFinishPaste(target: 42, frontmost: 43, written: 7, current: 7))
        #expect(!PasteboardWriter.canFinishPaste(target: 42, frontmost: 42, written: 7, current: 8))
    }

    @Test func embeddedNullDoesNotTruncateClipboardText() throws {
        let db = try Database(path: ":memory:")
        let payload = text("first\0second 中文")
        let id = try db.upsert(payload: payload)
        #expect(try db.item(id: id)?.text == payload.text)
        #expect(try db.fetch().first?.text == payload.text)
    }

    @Test func filePreviewShowsThreeNamesButSearchIncludesEveryPath() throws {
        let db = try Database(path: ":memory:")
        let paths = (1...5_000).map { "/test/样本 \($0).png" }
        let id = try db.upsert(payload: ClipPayload(kind: .files, fileURLs: paths))
        var item = try #require(try db.item(id: id))
        #expect(item.preview == "样本 1.png, 样本 2.png, 样本 3.png 等 5000 项")
        #expect(HistorySearch.matches(item, needle: "样本 5000.png"))
        item.fileURLs = Array(paths.prefix(4))
        #expect(item.preview == "样本 1.png, 样本 2.png, 样本 3.png 等 4 项")
        #expect(HistorySearch.matches(item, needle: "样本 4.png"))
        item.fileURLs.removeLast()
        #expect(item.preview == "样本 1.png, 样本 2.png, 样本 3.png")
        item.fileURLs.removeLast()
        #expect(item.preview == "样本 1.png, 样本 2.png")
        item.fileURLs.removeLast()
        #expect(item.preview == "样本 1.png")
    }

    @Test func fileBoundariesPreservePinnedLegacyItemsAndSeparateNewCopies() throws {
        let db = try Database(path: ":memory:")
        // Both payloads used to hash the same bytes, "files/tmp/a/tmp/b".
        let legacy = "16a3d72cdfd309797a54d78fb5c6e1c02daa9aad0bdb7fc8a8b2457e5749b8e0"
        let pair = ClipPayload(kind: .files, fileURLs: ["/tmp/a", "/tmp/b"])
        let nested = ClipPayload(kind: .files, fileURLs: ["/tmp/a/tmp/b"])
        #expect(ClipIdentity(payload: pair).legacyHash == legacy)
        #expect(ClipIdentity(payload: nested).legacyHash == legacy)
        #expect(ClipIdentity(payload: pair).hash != ClipIdentity(payload: nested).hash)
        let pinned = try db.upsert(hash: legacy, payload: pair)
        try db.setPinned(id: pinned, pinned: true)
        let new = try db.upsert(payload: nested)
        #expect(new != pinned)
        #expect(try db.item(id: pinned)?.fileURLs == pair.fileURLs)
        #expect(try db.item(id: new)?.pinned == false)
        #expect(try db.upsert(payload: pair) == pinned)
        #expect(try db.item(id: pinned)?.copyCount == 1)
        #expect(try db.count() == 2)
        try db.delete(ids: [pinned])
        #expect(try db.upsert(payload: nested) == new)
    }

    @Test func unchangedTextKeysAndConcurrentCompoundCopies() async throws {
        let identity = ClipIdentity(payload: text("hello"))
        #expect(identity.hash == "6ac4e8f0f5c06c895def17c0aab96823e11d8788cd6eb682d1a17025d78a27f1")
        #expect(identity.legacyHash == nil)
        let db = try Database(path: ":memory:")
        let first = ClipPayload(kind: .files, fileURLs: ["/a", "/b"])
        let second = ClipPayload(kind: .files, fileURLs: ["/a/b"])
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask { try db.upsert(payload: index.isMultiple(of: 2) ? first : second) }
            }
            try await group.waitForAll()
        }
        let items = try db.fetch()
        #expect(Set(items.map(\.fileURLs)) == [first.fileURLs, second.fileURLs])
        #expect(items.map(\.copyCount) == [19, 19])
    }

    @Test func mixedTextAndFileBoundariesRemainDistinct() throws {
        let db = try Database(path: ":memory:")
        let first = ClipPayload(kind: .mixed, text: "name", fileURLs: ["/x/y"])
        let second = ClipPayload(kind: .mixed, text: "name/x", fileURLs: ["/y"])
        let a = try db.upsert(payload: first)
        let b = try db.upsert(payload: second)
        #expect(a != b)
        #expect(try db.item(id: a)?.text == "name")
        #expect(try db.item(id: b)?.text == "name/x")
    }

    @Test func failedUpdatesAndRetentionReportErrors() throws {
        let directory = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("history.sqlite").path
        let db = try Database(path: path)
        let id = try db.upsert(hash: "a", payload: text("a"), at: now)

        var connection: OpaquePointer?
        try #require(sqlite3_open(path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        for action in ["DELETE", "UPDATE"] {
            let trigger = """
            CREATE TRIGGER reject_\(action) BEFORE \(action) ON items
            BEGIN SELECT RAISE(ABORT, 'test failure'); END;
            """
            try #require(sqlite3_exec(connection, trigger, nil, nil, nil) == SQLITE_OK)
        }
        #expect(throws: DatabaseError.self) { try db.bumpCopyCount(id: id) }
        #expect(throws: DatabaseError.self) { try db.trim(maxItems: 0) }
        #expect(throws: DatabaseError.self) { try db.prune(olderThanDays: 1, now: now.addingTimeInterval(172_800)) }
        #expect(try db.count() == 1)
    }

    @Test func concurrentCopiesShareOneRow() async throws {
        let db = try Database(path: ":memory:")
        let payload = text("one")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<40 {
                group.addTask { try db.upsert(hash: "one", payload: payload) }
            }
            try await group.waitForAll()
        }
        #expect(try db.count() == 1)
        #expect(try db.fetch().first?.copyCount == 39)
    }

    @Test func searchCountsRespectMixedItemsAndSearchableFields() throws {
        let db = try Database(path: ":memory:")
        let mixed = ClipPayload(kind: .mixed, imagePNG: Data([3]), fileURLs: ["/Users/中文/ABC.png"],
                                sourceApp: "Preview")
        try db.upsert(hash: "a", payload: mixed, at: now)
        try db.upsert(hash: "b", payload: text("aBc"), at: now.addingTimeInterval(-1))
        let items = try db.fetch()
        for query in ["中文", "  prevIEW\n", "混合内容", "png"] {
            let search = HistorySearch(items: items, query: query)
            #expect(search.count(for: .all) == 1)
            #expect(search.count(for: .image) == 1)
            #expect(search.count(for: .file) == 1)
            #expect(search.items(for: .text).isEmpty)
        }
        for query in ["", "   ", "ABC"] {
            let search = HistorySearch(items: items, query: query)
            #expect(search.items(for: .all) == items)
            for filter in ClipFilter.allCases {
                #expect(search.count(for: filter) == items.filter(filter.matches).count)
            }
        }
        #expect(HistorySearch(items: items, query: "nothing").count(for: .all) == 0)
    }

    @Test func historyIndexAndNewestImageRespectRetentionPinsAndTies() throws {
        let db = try Database(path: ":memory:")
        let image = ClipPayload(kind: .image, imagePNG: Data([1]), fileURLs: [])
        let older = now.addingTimeInterval(-3 * 86_400)
        let pin = try db.upsert(hash: "pinned", payload: image, at: older)
        try db.setPinned(id: pin, pinned: true)
        try db.upsert(hash: "expired", payload: image, at: older.addingTimeInterval(1))
        #expect(try db.newestImage(retentionDays: 1, now: now)?.id == pin)
        let olderImage = try db.upsert(hash: "first", payload: image, at: now)
        let newerImage = try db.upsert(hash: "second", payload: image, at: now)
        try db.setPinned(id: olderImage, pinned: true)
        #expect(try db.newestImage(retentionDays: 1, now: now)?.id == newerImage)
        let rich = try db.upsert(payload: ClipPayload(kind: .richText, text: "Résumé", fileURLs: []), at: now)
        let index = try db.historyIndex(after: 1, retentionDays: 1, now: now)
        #expect(index[.all] == [pin, rich, newerImage])
        #expect(index[.image] == [pin, newerImage])
        #expect(index[.file].isEmpty)
        #expect(index[.text] == [rich])
        #expect(try index.searching("RE\u{301}SUMÉ", in: db)[.all] == [rich])
        let records = try db.historyPage(index[.all][...])
        #expect(records.map(\.id) == index[.all])
    }

    @Test func trimmingBreaksTimestampTiesInDisplayOrder() throws {
        let db = try Database(path: ":memory:")
        for value in ["first", "second", "third"] {
            try db.upsert(hash: value, payload: text(value), at: now)
        }
        let latest = try db.fetch(limit: 2)
        #expect(latest.compactMap(\.text) == ["third", "second"])
        try db.trim(maxItems: 2)
        #expect(try db.fetch() == latest)
    }

    @Test func autoVacuumAndSpaceReclamationShrinkDatabaseAndMigrateLegacyMode() throws {
        let directory = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("vacuum.sqlite").path
        let blob = Data(repeating: 0xAB, count: 64 * 1024)
        let db = try Database(path: path)
        #expect(try db.autoVacuumMode() == 2)

        for index in 0..<24 {
            let payload = ClipPayload(kind: .image, imagePNG: blob, fileURLs: [])
            try db.upsert(hash: "img-\(index)", payload: payload,
                          at: now.addingTimeInterval(-Double(index) * 86_400))
        }
        // Checkpoint WAL into the main file before measuring main-file shrinkage.
        var walConn: OpaquePointer?
        try #require(sqlite3_open(path, &walConn) == SQLITE_OK)
        try #require(sqlite3_exec(walConn, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(walConn)
        let peakSize = try FileManager.default.attributesOfItem(atPath: path)[.size] as? Int ?? 0
        #expect(peakSize > 1024 * 1024)

        try db.prune(olderThanDays: 10, now: now)
        #expect(try db.freelistPageCount() == 0)

        try db.trim(maxItems: 2)
        #expect(try db.freelistPageCount() == 0)

        try db.clearAll(keepingPinned: false)
        let clearedSize = try FileManager.default.attributesOfItem(atPath: path)[.size] as? Int ?? 0
        let walSize = (try? FileManager.default.attributesOfItem(atPath: path + "-wal")[.size] as? Int) ?? 0
        #expect(try db.freelistPageCount() == 0)
        #expect(clearedSize + walSize < peakSize / 2)

        // Legacy auto_vacuum=0 database migrates to INCREMENTAL on clearAll.
        let legacyPath = directory.appendingPathComponent("legacy.sqlite").path
        var raw: OpaquePointer?
        try #require(sqlite3_open(legacyPath, &raw) == SQLITE_OK)
        defer { sqlite3_close(raw) }
        try #require(sqlite3_exec(raw, "PRAGMA auto_vacuum = NONE; CREATE TABLE t(x INTEGER);", nil, nil, nil) == SQLITE_OK)
        let legacyDB = try Database(path: legacyPath)
        #expect(try legacyDB.autoVacuumMode() == 0)
        try legacyDB.upsert(hash: "legacy-img", payload: ClipPayload(kind: .image, imagePNG: blob, fileURLs: []))
        try legacyDB.clearAll(keepingPinned: false)
        #expect(try legacyDB.autoVacuumMode() == 2)
        #expect(try legacyDB.freelistPageCount() == 0)
    }

    @Test func historyIndexSearchHandlesASCIIWildcardsUnicodeAndKindNames() throws {
        let db = try Database(path: ":memory:")
        let wildcard = try db.upsert(payload: ClipPayload(kind: .text, text: "100%_a\\b", fileURLs: [], sourceApp: "Notes"), at: now)
        let plain = try db.upsert(payload: ClipPayload(kind: .text, text: "100XXaYb", fileURLs: [], sourceApp: "Finder"), at: now)
        let mixed = try db.upsert(payload: ClipPayload(kind: .mixed, text: "alpha", fileURLs: ["/dir/file_1.png"], sourceApp: "Preview"), at: now)
        let escapedPath = try db.upsert(payload: ClipPayload(kind: .files, fileURLs: ["/dir/a\"b\\c.txt"]), at: now)
        let unicode = try db.upsert(payload: ClipPayload(kind: .richText, text: "Résumé", fileURLs: []), at: now)
        let index = try db.historyIndex(after: 0, retentionDays: 0, now: now)

        #expect(Set(index[.all]) == Set([wildcard, plain, mixed, escapedPath, unicode]))
        #expect(try index.searching("100%_a\\b", in: db)[.all] == [wildcard])
        #expect(try index.searching("file_1.png", in: db)[.all] == [mixed])
        #expect(try index.searching("/dir/file_1.png", in: db)[.all] == [mixed])
        #expect(try index.searching("/dir/a\"b\\c.txt", in: db)[.all] == [escapedPath])
        #expect(try index.searching("preview", in: db)[.all] == [mixed])
        #expect(try index.searching("混合内容", in: db)[.all] == [mixed])
        #expect(try index.searching("RE\u{301}SUMÉ", in: db)[.all] == [unicode])
    }
}
