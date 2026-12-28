import Foundation
import Testing
@testable import Unseen

@MainActor
struct HistoryPreviewTests {
    @Test func menuPreviewsTheClickedRowAndRejectsStaleRows() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.preview.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(settings: AppSettings(defaults: defaults), storageDirectory: root)
        let first = try #require(model.history.store(ClipPayload(kind: .text, text: "first", fileURLs: [])))
        let second = try #require(model.history.store(ClipPayload(kind: .text, text: "second", fileURLs: [])))
        let selection = model.selection
        let rows = selection.filteredItems
        try #require(rows.map(\.id) == [second, first])
        var requests: [Int64?] = []
        let menuRows = rows.map { item in
            ClipRowView(model: model, item: item, isSelected: item.id == second,
                        onPreview: { requests.append(selection.selectedItem?.id) })
        }
        menuRows[1].preview()
        #expect(selection.selectedItem?.id == first)
        menuRows[0].preview()
        #expect(requests == [first, second])
        selection.searchText = "second"
        menuRows[1].preview()
        #expect(requests == [first, second])
        #expect(selection.selectedItem?.id == second)
    }

    @Test func previewFollowsSelectionDuringSearchAndRemoval() async throws {
        let db = try Database(path: ":memory:")
        try db.upsert(payload: ClipPayload(kind: .text, text: "older", fileURLs: []))
        try db.upsert(payload: ClipPayload(kind: .text, text: "newer", fileURLs: []))
        let rows = try db.fetch()
        try #require(rows.count == 2)
        let selection = HistorySelection()
        let index = try db.historyIndex(after: 1, retentionDays: 0, now: Date())
        selection.replaceItems([rows[0]], older: index, database: db)
        #expect(HistoryPreview(selection) == .item(rows[0]))
        selection.moveSelection(by: 1)
        #expect(HistoryPreview(selection) == .item(rows[1]))
        selection.searchText = "older"
        #expect(HistoryPreview(selection) == .searching)
        await selection.searchTask?.value
        #expect(HistoryPreview(selection) == .item(rows[1]))
        selection.searchText = "missing"
        #expect(HistoryPreview(selection) == .searching)
        await selection.searchTask?.value
        #expect(HistoryPreview(selection) == .empty)
        selection.reset()
        #expect(HistoryPreview(selection) == .item(rows[0]))
        selection.replaceItems([rows[1]])
        #expect(HistoryPreview(selection) == .item(rows[1]))
        selection.replaceItems([])
        #expect(HistoryPreview(selection) == .empty)
    }
}
