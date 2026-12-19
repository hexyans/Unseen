import Foundation
import Testing
@testable import Unseen

struct PrivacyWallpaperStoreTests {
    private func pixel() throws -> Data {
        try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
    }

    @Test func removingOneCopyPreservesSourceOtherCopiesAndLegacyFile() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrivacyWallpaperStore(directory: root.appendingPathComponent("wallpapers"))
        #expect(try store.list().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.directory.path))

        let source = root.appendingPathComponent("personal.png")
        let bytes = try pixel()
        try bytes.write(to: source)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: false)
        let legacy = store.directory.appendingPathComponent("wallpaper.png")
        try bytes.write(to: legacy)
        #expect(try store.list() == [.legacy])
        #expect(store.image(.legacy, maxPixelSize: 32) != nil)

        let first = try store.importImage(from: source).id
        let second = try store.importImage(from: source).id
        #expect(first != second)
        try store.remove(first)
        try store.remove(first)
        #expect(store.image(first, maxPixelSize: 32) == nil)
        #expect(try store.list() == [second, .legacy])
        #expect(try Data(contentsOf: legacy) == bytes)
        try store.remove(.legacy)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        #expect(store.image(second, maxPixelSize: 32) != nil)
        #expect(try Data(contentsOf: source) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).count == 1)
    }

    @Test func listOrdersByCreationDateThenNameAndAlwaysKeepsLegacyLast() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrivacyWallpaperStore(directory: root)
        let ids = (0..<3).map { _ in UUID() }.sorted { $0.uuidString < $1.uuidString }
        for (index, id) in ids.enumerated() {
            let file = root.appendingPathComponent("wallpaper-\(id).png")
            try pixel().write(to: file)
            let date = Date(timeIntervalSince1970: index == 2 ? 1_700_000_000 : 1_600_000_000)
            try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: file.path)
        }
        try pixel().write(to: root.appendingPathComponent("wallpaper.png"))
        #expect(try store.list() == [.imported(ids[2]), .imported(ids[0]), .imported(ids[1]), .legacy])
    }

    @Test func ignoresUnrelatedFilesAndRefusesToReadOrDeleteLinksAndDirectories() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrivacyWallpaperStore(directory: root)
        let bytes = try pixel()
        for name in ["other.png", ".\(UUID()).png", "wallpaper-foo.png", "wallpaper-\(UUID()).jpg"] {
            try bytes.write(to: root.appendingPathComponent(name))
        }
        let id = UUID()
        let folder = root.appendingPathComponent("wallpaper-\(id).png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let target = folder.appendingPathComponent("wallpaper.png")
        try bytes.write(to: target)
        let link = root.appendingPathComponent("wallpaper.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect(try store.list().isEmpty)
        #expect(store.image(.legacy, maxPixelSize: 32) == nil)
        #expect(throws: (any Error).self) { try store.remove(.legacy) }
        #expect(throws: (any Error).self) { try store.remove(.imported(id)) }
        #expect(try Data(contentsOf: link) == bytes)
    }

    @Test func refusesRedirectedStorageDirectory() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let file = target.appendingPathComponent("wallpaper.png")
        let bytes = try pixel()
        try bytes.write(to: file)
        let link = root.appendingPathComponent("wallpapers", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let store = PrivacyWallpaperStore(directory: root.appendingPathComponent("wallpapers", isDirectory: true))

        #expect(throws: (any Error).self) { _ = try store.list() }
        #expect(store.image(.legacy, maxPixelSize: 32) == nil)
        #expect(throws: (any Error).self) { try store.remove(.legacy) }
        #expect(throws: (any Error).self) { _ = try store.importImage(from: file) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path) == ["wallpaper.png"])
        #expect(try Data(contentsOf: file) == bytes)
    }
}
