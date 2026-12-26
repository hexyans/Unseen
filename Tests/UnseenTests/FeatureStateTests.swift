import AppKit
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
