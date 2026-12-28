import AppKit
import SQLite3
import Testing
@testable import Unseen

@MainActor
struct FeatureStateTests {
    @Test func selectionClampsAfterFilteringDeletionAndReset() throws {
        let db = try Database(path: ":memory:")
        try db.upsert(payload: ClipPayload(kind: .text, text: "one", fileURLs: []))
        try db.upsert(payload: ClipPayload(kind: .image, text: nil, imagePNG: Data([42]), fileURLs: []))
        let rows = try db.fetch()
        try #require(rows.count == 2)
        let state = HistorySelection()
        state.replaceItems(rows)
        state.moveSelection(by: 5)
        #expect(state.selectedIndex == 1)
        state.filter = .image
        #expect(state.selectedItem?.hasImage == true && state.selectedIndex == 0)
        state.searchText = "one"
        #expect(state.selectedItem == nil && state.count(for: .text) == 1)
        state.reset()
        #expect(state.filteredItems == rows && state.selectedItem == rows.first)
        state.select(rows[1])
        #expect(state.selectedIndex == 1)
        state.replaceItems([rows[0]])
        #expect(state.selectedItem == rows.first && state.selectedIndex == 0)
        state.replaceItems([])
        state.moveSelection(by: -1)
        #expect(state.selectedItem == nil && state.selectedIndex == 0)
    }

    @Test func historyRowsKeepTheirPositionsAndIdentityAcrossRefreshes() throws {
        let selection = HistorySelection()
        #expect(selection.indexedRows.isEmpty)
        let db = try Database(path: ":memory:")
        for i in 0..<12 {
            let group = i.isMultiple(of: 2) ? "even" : "odd"
            try db.upsert(payload: ClipPayload(kind: .text, text: "\(group) \(i)", fileURLs: []))
        }
        let items = try db.fetch()
        selection.replaceItems(items)
        let original = selection.indexedRows
        selection.moveSelection(by: 8)
        #expect(original.prefix(9).last?.element == selection.selectedItem)
        #expect(original.prefix(9).map(\.offset) == Array(0..<9))

        selection.searchText = "even"
        let filtered = selection.indexedRows
        selection.reset()
        selection.replaceItems(Array(items.reversed()))
        #expect(selection.indexedRows.map(\.element.id) == items.reversed().map(\.id))
        selection.replaceItems([])
        // SwiftUI can still request rows from an earlier version of the list.
        #expect(original.map(\.element) == items)
        #expect(filtered.map(\.offset) == Array(0..<6))
        #expect(filtered.map(\.element) == items.filter { $0.text?.hasPrefix("even") == true })
    }

    @Test(arguments: [0, 500, 501])
    func unpinningExpiredHistoryUpdatesTheListCount(recent: Int) async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.count.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.clipboard.retentionDays = 7
        settings.clipboard.maxItems = 1_000
        let db = try Database(path: root.appendingPathComponent("history.sqlite").path)
        let expired = try db.upsert(payload: ClipPayload(kind: .text, text: "expired", fileURLs: []),
                                    at: Date().addingTimeInterval(-8 * 86_400))
        try db.setPinned(id: expired, pinned: true)
        for index in 0..<recent {
            try db.upsert(payload: ClipPayload(kind: .text, text: "recent \(index)", fileURLs: []))
        }
        let history = ClipboardStore(directory: root, settings: settings.clipboard) { Issue.record("\($0)") }
        #expect(history.retainedCount == recent + 1)
        history.togglePin(try #require(history.items.first))
        #expect(history.selection.count(for: .all) == recent)
        #expect(history.retainedCount == recent)
        #expect(history.totalCount == recent + 1)
        #expect(try db.count() == recent + 1)
        history.selection.searchText = "no match"
        history.selection.filter = .image
        await history.selection.searchTask?.value
        #expect(history.selection.filteredItems.isEmpty)
        #expect(history.retainedCount == recent)
    }

    @Test func retainedHistoryBeyondFiveHundredIsSearchable() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.retained.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.clipboard.maxItems = 501
        let db = try Database(path: root.appendingPathComponent("history.sqlite").path)
        let at = Date()
        let pinned = try db.upsert(payload: ClipPayload(kind: .text, text: "saved", fileURLs: []),
                                   at: at.addingTimeInterval(-172_800))
        try db.setPinned(id: pinned, pinned: true)
        let oldImage = try db.upsert(payload: ClipPayload(kind: .mixed, text: "合成样本", imagePNG: Data([1]),
                                                         fileURLs: ["/test/Archived.png"], sourceApp: "Example"),
                                     at: at.addingTimeInterval(-60))
        for n in 1...500 {
            try db.upsert(payload: ClipPayload(kind: .text, text: "row \(n)", fileURLs: []), at: at)
        }
        let history = ClipboardStore(directory: root, settings: settings.clipboard) { Issue.record("\($0)") }
        let selection = history.selection
        #expect(history.totalCount == 502)
        #expect(selection.count(for: .all) == 502)
        #expect(selection.count(for: .text) == 501)
        #expect(selection.items.first?.id == pinned)
        #expect(try history.newestImage()?.id == oldImage)
        #expect(selection.filteredItems.count == 500 && selection.hasMore)
        let firstPage = selection.indexedRows
        selection.moveSelection(by: 499)
        selection.moveSelection(by: 1)
        #expect(selection.selectedItem?.text == "row 1")
        #expect(selection.filteredItems.count == 502 && !selection.hasMore)
        #expect(firstPage.last?.offset == 499)
        #expect(selection.indexedRows.last?.offset == 501)
        #expect(selection.indexedRows.last?.element.id == oldImage)
        #expect(Set(selection.filteredItems.map(\.id)).count == 502)
        selection.filter = .image
        #expect(selection.selectedItem?.id == oldImage)
        for term in ["archived.png", "合成", "exaMPLE", "混合内容"] {
            selection.searchText = term
            await selection.searchTask?.value
            #expect(selection.count(for: .file) == 1)
            #expect(selection.selectedItem?.id == oldImage)
        }
        selection.searchText = "sample"
        let stale = selection.searchTask
        selection.searchText = "archived"
        selection.filter = .file
        await selection.searchTask?.value
        await stale?.value
        #expect(selection.selectedItem?.id == oldImage)
        selection.searchText = "row 500"
        let cancelled = selection.searchTask
        selection.reset()
        await cancelled?.value
        #expect(selection.selectedItem?.text == "saved" && selection.count(for: .all) == 502)
        selection.searchText = "row 500"
        #expect(selection.selectedItem?.text == "row 500")
        await selection.searchTask?.value
        #expect(selection.count(for: .all) == 1 && !selection.isSearching)
        selection.searchText = "archived"
        let beforeDelete = selection.searchTask
        history.delete(try #require(try db.item(id: oldImage)))
        await beforeDelete?.value
        await selection.searchTask?.value
        #expect(selection.filteredItems.isEmpty && selection.count(for: .all) == 0)
    }

    @Test func refreshingADeepSelectionKeepsItsRowUntilRemoved() async throws {
        let db = try Database(path: ":memory:")
        let now = Date()
        for i in 1...1_002 {
            try db.upsert(payload: ClipPayload(kind: .text, text: "sample \(i)", fileURLs: []), at: now)
        }
        let selection = HistorySelection()
        func reload() throws {
            let rows = try db.fetch(limit: HistorySelection.pageSize)
            let index = try db.historyIndex(after: rows.count, retentionDays: 0, now: now)
            selection.replaceItems(rows, older: index, database: db)
        }
        try reload()
        selection.loadMore()
        selection.loadMore()
        #expect(selection.filteredItems.count == 1_002 && !selection.hasMore)
        let item = selection.filteredItems[799]
        selection.select(item)
        try reload()
        #expect(selection.selectedIndex == 799 && selection.selectedItem?.id == item.id)
        selection.searchText = "sample"
        await selection.searchTask?.value
        selection.loadMore()
        selection.select(item)
        let neighbor = selection.filteredItems[798]
        try db.delete(ids: [neighbor.id])
        try reload()
        #expect(selection.selectedItem == nil)
        await selection.searchTask?.value
        #expect(selection.selectedIndex == 798 && selection.selectedItem?.id == item.id)
        try reload()
        let clicked = selection.filteredItems[7]
        selection.select(clicked)
        await selection.searchTask?.value
        #expect(selection.selectedItem?.id == clicked.id)
        selection.loadMore()
        selection.select(item)
        try reload()
        selection.moveSelection(by: 1)
        await selection.searchTask?.value
        #expect(selection.selectedItem?.id == selection.items.first?.id)
        selection.loadMore()
        selection.select(item)
        try db.delete(ids: [item.id])
        try reload()
        #expect(selection.selectedItem == nil)
        await selection.searchTask?.value
        #expect(selection.selectedIndex == 798 && selection.selectedItem?.text == "sample 202")
    }

    @Test func committedCopyRemainsVisibleWhenRetentionFails() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.retention.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.clipboard.maxItems = 1
        var errors: [String] = []
        let history = ClipboardStore(directory: root, settings: settings.clipboard) { errors.append($0) }
        let previous = try #require(history.store(ClipPayload(kind: .text, text: "first", fileURLs: [])))
        var db: OpaquePointer?
        try #require(sqlite3_open(history.storageURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let trigger = """
            CREATE TRIGGER reject_trim BEFORE DELETE ON items
            BEGIN SELECT RAISE(ABORT, 'synthetic retention failure'); END;
            """
        try #require(sqlite3_exec(db, trigger, nil, nil, nil) == SQLITE_OK)

        let committed = try #require(history.store(ClipPayload(kind: .text, text: "second", fileURLs: [])))
        #expect(errors.count == 1 && errors.first?.contains("synthetic retention failure") == true)
        #expect(history.totalCount == 2 && history.items.map(\.id) == [committed, previous])
        #expect(history.selection.selectedItem?.id == committed)

        try #require(sqlite3_exec(db, "DROP TRIGGER reject_trim", nil, nil, nil) == SQLITE_OK)
        history.refreshRetention()
        #expect(history.totalCount == 1 && history.items.map(\.id) == [committed])
        #expect(history.selection.selectedItem?.id == committed && errors.count == 1)
    }

    @Test func cachedImagesFollowHistoryIdentityAndDeletion() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.images.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(settings: AppSettings(defaults: defaults), storageDirectory: root)
        let history = model.history
        let context = try #require(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let bitmap = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
        let bytes = try #require(bitmap.representation(using: .png, properties: [:]))
        let payload = ClipPayload(kind: .image, text: nil, imagePNG: bytes, thumbnailPNG: bytes, fileURLs: [])
        let id = try #require(history.store(payload))
        let item = try #require(history.items.first)
        #expect(history.thumbnailImage(for: item) != nil)
        #expect(history.previewImage(for: item) != nil)
        history.protectFromTrimming(item)
        #expect(history.store(payload) == id)
        history.clearHistory(keepingPinned: true)
        #expect(history.items.first?.id == id)
        #expect(try history.imageData(forItemID: id) == bytes)
        #expect(history.thumbnailImage(for: item) != nil)
        #expect(history.previewImage(for: item) != nil)
        history.delete(item)
        #expect(history.items.isEmpty && history.totalCount == 0)
        #expect(history.thumbnailImage(for: item) == nil)
        #expect(history.previewImage(for: item) == nil)
        #expect(model.lastError == nil)
    }

    @Test func accessibilityIsReadOnlyOnInitializationAndRefresh() {
        var values = [false, true, false]
        let permissions = PermissionState(readTrust: { values.removeFirst() })
        #expect(!permissions.accessibilityTrusted)
        #expect(!permissions.accessibilityTrusted)
        #expect(permissions.refreshAccessibilityStatus())
        #expect(permissions.accessibilityTrusted)
        #expect(!permissions.refreshAccessibilityStatus())
        #expect(values.isEmpty)
    }
}
