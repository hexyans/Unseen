import Foundation
import Testing
@testable import Unseen

@MainActor
struct PinboardTests {
    private func fixture(_ body: (URL, UserDefaults) throws -> Void) throws {
        let root = try makeTestDirectory()
        let suite = "UnseenTests.pins.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        try body(root, defaults)
    }

    private func record(_ file: String? = nil) -> PinnedImage {
        PinnedImage(itemID: file == nil ? 17 : -1, fileName: file, x: 2, y: 3, width: 240, height: 150)
    }

    @Test func unavailableDatabasePreservesPinsButConfirmedMissingRowsArePruned() throws {
        try fixture { root, defaults in
            let pin = record()
            let bytes = try JSONEncoder().encode([pin])
            defaults.set(bytes, forKey: "pinnedImages")
            let unavailable = root.appendingPathComponent("history.sqlite")
            try FileManager.default.createDirectory(at: unavailable, withIntermediateDirectories: false)
            let model = AppModel(settings: AppSettings(defaults: defaults), storageDirectory: root)
            #expect(model.lastError != nil)
            #expect(model.pinboard.pins == [pin])
            #expect(defaults.data(forKey: "pinnedImages") == bytes)

            try FileManager.default.removeItem(at: unavailable)
            let reopened = AppModel(settings: AppSettings(defaults: defaults), storageDirectory: root)
            #expect(reopened.lastError == nil)
            #expect(reopened.pinboard.pins.isEmpty)
        }
    }

    @Test func unpinOnlyRemovesOwnedFiles() throws {
        try fixture { root, defaults in
            let folder = root.appendingPathComponent("pins")
            let nested = folder.appendingPathComponent("folder")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            let other = root.appendingPathComponent("other.png")
            let inside = nested.appendingPathComponent("saved.png")
            let owned = folder.appendingPathComponent("pin.png")
            let link = folder.appendingPathComponent("link.png")
            try Data([1]).write(to: other)
            try Data([2]).write(to: inside)
            try Data([3]).write(to: owned)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
            let records = [record("../other.png"), record("folder"), record("pin.png"), record("link.png")]
            defaults.set(try JSONEncoder().encode(records), forKey: "pinnedImages")
            let board = Pinboard(defaults: defaults, directory: folder)
            #expect(board.imageData(for: records[0]) == nil)
            #expect(board.imageData(for: records[2]) == Data([3]))
            #expect(board.imageData(for: records[3]) == nil)
            board.unpinAll()
            #expect(board.count == 0)
            #expect(try Data(contentsOf: other) == Data([1]))
            #expect(try Data(contentsOf: inside) == Data([2]))
            #expect(!FileManager.default.fileExists(atPath: owned.path))
            #expect(FileManager.default.fileExists(atPath: link.path))
        }
    }

    @Test func lastEditSurvivesImmediateQuitAndSharedFilesSurviveOneUnpin() throws {
        try fixture { root, defaults in
            let store = PinStore(defaults: defaults, directory: root)
            let name = try store.saveImage(Data([1, 2]))
            let first = record(name)
            let second = record(name)
            store.persist([first, second])
            let board = Pinboard(defaults: defaults, directory: root)
            board.unpin(first.id)
            #expect(try store.image(named: name) == Data([1, 2]))
            board.setOpacity(second.id, 0.2)
            board.setOpacity(second.id, 0.6)
            board.flushPendingChanges()
            #expect(store.load().map(\.opacity) == [0.6])
            board.unpin(second.id)
            #expect(try store.image(named: name) == nil)
            #expect(store.load().isEmpty)
        }
    }
}
