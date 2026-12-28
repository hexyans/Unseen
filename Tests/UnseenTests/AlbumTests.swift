import Foundation
import Observation
import Testing
@testable import Unseen

@MainActor
struct AlbumTests {
    @Test func recordRoundTripAndPrune() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AlbumStore(directory: root)
        let bytes = Data([1, 2])
        let saved = try #require(store.save(pngData: bytes, itemID: 23, sourceName: "shot.png",
                                             sourceFolder: "/tmp/work", photoAssetID: "asset-id"))
        let reopened = AlbumStore(directory: root)
        let record = try #require(reopened.load(for: 23))
        #expect(record.id == saved.id && record.photoAssetID == "asset-id")
        #expect(record.originText == "来自 work/shot.png")
        #expect(reopened.imageData(for: record) == bytes)
        try FileManager.default.removeItem(at: store.fileURL(for: record.id))
        #expect(reopened.pruneMissingFiles() == 1)
        #expect(reopened.load().isEmpty)
    }

    @Test func corruptIndexSurvivesSaveAndDelete() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AlbumStore(directory: root)
        let saved = try #require(store.save(pngData: Data([1]), itemID: 1))
        let damaged = Data("incomplete index".utf8)
        try damaged.write(to: store.indexURL)
        #expect(store.load().isEmpty)
        #expect(store.save(pngData: Data([2]), itemID: 2) == nil)
        store.delete(saved)
        #expect(try Data(contentsOf: store.indexURL) == damaged)
        #expect(store.imageData(for: saved) == Data([1]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).count == 2)
    }

    @Test func unwriteableIndexLeavesNoOrphanImage() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AlbumStore(directory: root)
        try FileManager.default.createDirectory(at: store.indexURL, withIntermediateDirectories: false)
        #expect(store.save(pngData: Data([1]), itemID: 1) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["album.json"])
    }
}

private actor TestPhotos: PhotosImporting {
    private(set) var saves = 0
    var beforeAccepting: (@Sendable () async -> Void)?

    init(beforeAccepting: (@Sendable () async -> Void)? = nil) {
        self.beforeAccepting = beforeAccepting
    }

    func requestAccess() -> Bool { true }
    func addImage(_ pngData: Data, filename: String?) async -> PhotosLibrary.Outcome {
        saves += 1
        await beforeAccepting?()
        return .added(localIdentifier: "asset-\(saves)")
    }
    func addVideo(at url: URL) -> PhotosLibrary.Outcome { .failed("unexpected video") }
}

extension AlbumTests {
    @Test func scanExcludesOnlyInternalMedia() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let album = root.appendingPathComponent("Album", isDirectory: true)
        for file in ["shot.png", "Album/private.png", "photos/Album/family.png", "photos/AlbumArt.png",
                     ".unseen-audio-123.mp4", ".unseen-recording-123.mp4", ".unseen-recording-work/a.mov"] {
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        func names(recursive: Bool) -> [String] {
            WatchedFolder(directory: root, recursive: recursive, album: album)
                .paths().map { URL(fileURLWithPath: $0).lastPathComponent }.sorted()
        }
        #expect(names(recursive: false) == ["shot.png"])
        #expect(names(recursive: true) == ["AlbumArt.png", "family.png", "shot.png"])
        #expect(WatchedFolder(directory: album, recursive: true, album: album).paths().isEmpty)
    }

    private func waitForPhotoSave(_ item: ClipItem, in album: AlbumModel) async throws {
        // Observe on the main actor before suspending so a fast save cannot be missed.
        let (changes, signal) = AsyncStream<Void>.makeStream()
        let saved = withObservationTracking {
            album.isSavedToPhotos(item)
        } onChange: {
            signal.finish()
        }
        guard !saved else { return }
        var iterator = changes.makeAsyncIterator()
        _ = await iterator.next()
        try #require(album.isSavedToPhotos(item))
    }

    @Test(.timeLimit(.minutes(1)))
    func repeatedManualSavePreservesMixedHistoryRow() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let photos = TestPhotos()
        let model = AppModel(settings: AppSettings(defaults: defaults), photos: photos, storageDirectory: root)
        let db = try Database(path: model.history.storageURL.path)
        let payload = ClipPayload(kind: .mixed, text: "caption", imagePNG: Data([3]),
                                  fileURLs: ["/tmp/abc.png"], sourceApp: "Preview")
        let id = try db.upsert(payload: payload)
        model.history.reload()
        let item = try #require(model.history.items.first)
        model.album.saveToPhotos(item)
        model.album.saveToPhotos(item)
        try await waitForPhotoSave(item, in: model.album)
        #expect(await photos.saves == 1)
        #expect(model.album.records.map(\.itemID) == [id])
        #expect(model.album.isSavedToPhotos(item))
        #expect(model.history.items.count == 1 && model.history.items.first?.pinned == true)
        #expect(model.history.items.first?.sourceApp == "Preview")
    }

    @Test(.timeLimit(.minutes(1)))
    func acceptedPhotoIsNotRetriedWhenAlbumIndexCannotBeWritten() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.album.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let photos = TestPhotos()
        let model = AppModel(settings: AppSettings(defaults: defaults), photos: photos, storageDirectory: root)
        try FileManager.default.createDirectory(at: model.album.store.indexURL, withIntermediateDirectories: true)
        let payload = ClipPayload(kind: .image, text: nil, imagePNG: Data([7]), fileURLs: [])
        let id = try #require(model.history.store(payload))
        let item = try #require(model.history.items.first)
        model.album.saveToPhotos(item)
        try await waitForPhotoSave(item, in: model.album)
        model.album.reload()
        #expect(model.album.records.isEmpty)
        #expect(model.album.isSavedToPhotos(item))
        #expect(model.lastError != nil)
        #expect(model.history.items.first?.id == id && model.history.items.first?.pinned == true)
        var message: String?
        model.album.onRequestShowMessage = { message = $0 }
        model.album.saveToPhotos(item)
        #expect(message?.contains("已经存入") == true)
        #expect(await photos.saves == 1)
    }

    @Test func failedImportIndexKeepsSourceAndSuppressesDuplicatePhoto() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.import.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let photos = TestPhotos()
        let model = AppModel(settings: AppSettings(defaults: defaults), photos: photos, storageDirectory: root)
        let input = root.appendingPathComponent("inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: model.album.store.indexURL, withIntermediateDirectories: true)
        model.settings.album.autoImportKeepOriginal = false
        model.settings.album.autoImportOpenPanel = true
        var opened = false
        model.onRequestOpenPanel = { opened = true }
        let watcher = model.folderWatcher
        watcher.restart(watching: input.path)
        defer { watcher.stop() }

        let url = input.appendingPathComponent("sample.png")
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        try png.write(to: url)
        await watcher.scanNowAndWait()
        #expect(watcher.lastError?.contains("已保留原文件") == true)
        #expect(try Data(contentsOf: url) == png)
        #expect(model.history.items.count == 1 && model.album.records.isEmpty)
        await watcher.scanNowAndWait()
        #expect(await photos.saves == 1)
        #expect(watcher.importedCount == 1 && !opened)
        #expect(try Data(contentsOf: url) == png)
    }

    @Test func stoppedWatcherNeverDeletesSourceAfterAsyncImport() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let (start, didStart) = AsyncStream<Void>.makeStream()
        let (finish, mayFinish) = AsyncStream<Void>.makeStream()
        let photos = TestPhotos {
            didStart.yield()
            for await _ in finish { break }
        }
        let model = AppModel(settings: settings, photos: photos, storageDirectory: root)
        settings.album.watchedFolderPath = root.path
        settings.album.autoImportKeepOriginal = false
        settings.album.autoImportOpenPanel = true
        var opened = false
        model.onRequestOpenPanel = { opened = true }
        model.folderWatcher.restart(watching: root.path)
        let url = root.appendingPathComponent("shot.png")
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        try png.write(to: url)
        let scan = Task {
            await model.folderWatcher.scanNowAndWait()
            didStart.finish()
        }
        for await _ in start { break }
        model.folderWatcher.stop()
        mayFinish.finish()
        await scan.value
        #expect(await photos.saves == 1)
        #expect(try Data(contentsOf: url) == png)
        #expect(!opened && model.folderWatcher.importedCount == 0)
    }
}
