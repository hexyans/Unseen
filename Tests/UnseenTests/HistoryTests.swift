import Foundation
import Testing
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
        let id = try db.upsert(hash: first.contentHash, payload: first, at: now)
        try db.setPinned(id: id, pinned: true)
        try db.bumpCopyCount(id: id)
        var second = first
        second.sourceApp = nil
        second.bundleID = nil
        second.thumbnailPNG = nil
        let later = now.addingTimeInterval(10)
        let repeated = try db.upsert(hash: second.contentHash, payload: second, at: later)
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
}
