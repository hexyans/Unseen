import SwiftUI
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

    @Test func hostedPreviewUpdatesWithoutReopeningThePanel() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.hostedPreview.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(settings: AppSettings(defaults: defaults), storageDirectory: root)
        let renderer = ImageRenderer(content: Color.blue.frame(width: 32, height: 32))
        let image = try #require(renderer.cgImage)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        _ = try #require(model.history.store(ClipPayload(kind: .image, imagePNG: png, fileURLs: [])))
        _ = try #require(model.history.store(ClipPayload(kind: .text, text: "text row", fileURLs: [])))

        var dismissals = 0
        let host = NSHostingView(rootView: QuickLookContent(model: model) { dismissals += 1 })
        host.frame = CGRect(x: 0, y: 0, width: 480, height: 540)
        // A text preview scrolls, while the image fits the available space.
        func hasScrollView(_ view: NSView) -> Bool {
            view is NSScrollView || view.subviews.contains { hasScrollView($0) }
        }
        func showsText() async -> Bool {
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            return hasScrollView(host)
        }
        #expect(await showsText())
        model.selection.moveSelection(by: 1)
        #expect(model.selection.selectedItem?.hasImage == true)
        #expect(await showsText() == false)
        model.selection.searchText = "text row"
        #expect(await showsText())
        #expect(dismissals == 0)
        model.selection.searchText = "missing"
        #expect(await showsText() == false)
        #expect(dismissals == 1)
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
