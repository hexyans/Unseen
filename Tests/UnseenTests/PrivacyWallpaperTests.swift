import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Unseen

struct PrivacyWallpaperTests {
    @Test @MainActor func firstFramesShareStorageAndEvictObsoleteDisplays() async throws {
        let cache = PrivacyWallpaperCache()
        let wide = CGSize(width: 1920, height: 1080)
        let portrait = CGSize(width: 900, height: 1600)
        let standard = CGSize(width: 1440, height: 900)
        await cache.prepare(.automatic, sizes: [wide, wide, portrait, standard]).value
        let frames = try [PrivacyWallpaper.wide, .portrait, .standard].map { choice in
            try #require(cache.image(for: choice))
        }
        #expect(frames.allSatisfy { max($0.width, $0.height) <= 1024 })
        #expect(cache.byteCount == frames.reduce(0) { $0 + $1.bytesPerRow * $1.height })
        #expect(cache.byteCount <= 12 * 1024 * 1024)
        await cache.prepare(.wide, sizes: [portrait, wide]).value
        #expect(cache.image(for: .wide) === frames[0])
        #expect(cache.image(for: .portrait) == nil && cache.image(for: .standard) == nil)
        let obsolete = cache.prepare(.standard, sizes: [wide])
        await cache.prepare(.portrait, sizes: [wide]).value
        await obsolete.value
        #expect(cache.image(for: .standard) == nil && cache.image(for: .portrait) != nil)
        await cache.prepare(.automatic, sizes: []).value
        #expect(cache.byteCount == 0)
    }

    @Test func automaticChoosesForEachDisplayWhileManualSelectionStaysFixed() {
        let portrait = CGSize(width: 1080, height: 1920)
        let wide = CGSize(width: 1920, height: 1080)
        let notebook = CGSize(width: 1512, height: 982)
        #expect(PrivacyWallpaper.automatic.resolved(for: portrait) == .portrait)
        #expect(PrivacyWallpaper.automatic.resolved(for: wide) == .wide)
        #expect(PrivacyWallpaper.automatic.resolved(for: notebook) == .standard)
        #expect(PrivacyWallpaper.wide.resolved(for: portrait) == .wide)
        #expect(PrivacyWallpaper.custom(.legacy).resolved(for: wide) == .custom(.legacy))
    }

    @Test func bundledImagesHaveExpectedOrientationAndDecodeAtPreviewSize() throws {
        for size in [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90), CGSize(width: 160, height: 100)] {
            let image = try #require(PrivacyWallpaper.automatic.image(for: size, maxPixelSize: 160))
            #expect(image.width == Int(size.width))
            #expect(image.height == Int(size.height))
        }
    }

    @Test func importedPhotosKeepOrientationAndSurviveSourceRemovalAndFurtherImports() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("wallpapers")
        let store = PrivacyWallpaperStore(directory: directory)
        #expect(try store.list().isEmpty)
        let photo = root.appendingPathComponent("photo.jpg")
        try writePhoto(to: photo, orientation: .right)
        let (first, preview) = try store.importImage(from: photo)
        #expect(preview.width * 2 == preview.height && preview.height <= 320)
        try FileManager.default.removeItem(at: photo)
        let reopened = PrivacyWallpaperStore(directory: directory)
        #expect(try reopened.list() == [first])
        let portrait = try #require(reopened.image(first, maxPixelSize: 32))
        #expect(portrait.width == 16 && portrait.height == 32)
        try writePhoto(to: photo, orientation: .up)
        let second = try reopened.importImage(from: photo).id
        let landscape = try #require(store.image(second, maxPixelSize: 32))
        #expect(landscape.width == 32 && landscape.height == 16)
        #expect(try Set(store.list()) == [first, second])
        #expect(store.image(first, maxPixelSize: 32)?.width == 16)
    }

    @Test @MainActor func batchImportSelectionPreviewAndDeletion() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrivacyWallpaperStore(directory: root.appendingPathComponent("wallpapers"))
        let previews = PrivacyWallpaperPreviews(store: store)
        let suite = "UnseenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let a = root.appendingPathComponent("first.jpg")
        let b = root.appendingPathComponent("second.jpg")
        let bad = root.appendingPathComponent("bad.jpg")
        try writePhoto(to: a, orientation: .right)
        try writePhoto(to: b, orientation: .up)
        try Data("broken".utf8).write(to: bad)
        let failures = await previews.importImages(from: [bad, a, b], settings: settings)
        #expect(failures.count == 1 && !previews.isBusy)
        #expect(previews.customIDs.count == 2)
        let first = try #require(settings.privacyWallpaper.customID)
        let second = try #require(previews.customIDs.first { $0 != first })
        let portrait = await previews.image(for: .custom(first), maxPixelSize: 2048)
        #expect(portrait?.width == 32 && portrait?.height == 64)
        settings.privacyWallpaper = .custom(second)
        _ = await previews.importImages(from: [bad], settings: settings)
        #expect(settings.privacyWallpaper == .custom(second))
        try FileManager.default.removeItem(at: b)
        let reopened = PrivacyWallpaperPreviews(store: store)
        try await reopened.load()
        #expect(Set(reopened.customIDs) == [first, second])
        let current = AppSettings(defaults: defaults)
        let expanded = await reopened.image(for: current.privacyWallpaper, maxPixelSize: 2048)
        #expect(expanded?.width == 64 && expanded?.height == 32)
        try await reopened.remove(first, settings: current)
        #expect(current.privacyWallpaper == .custom(second))
        #expect(reopened.customIDs == [second] && FileManager.default.fileExists(atPath: a.path))
        try await reopened.remove(second, settings: current)
        #expect(reopened.customIDs.isEmpty && current.privacyWallpaper == .automatic)
        #expect(AppSettings(defaults: defaults).privacyWallpaper == .automatic)
    }

    @Test func rejectedImportsKeepPreviousWallpaper() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrivacyWallpaperStore(directory: root.appendingPathComponent("wallpapers"))
        let photo = root.appendingPathComponent("photo.jpg")
        try writePhoto(to: photo, orientation: .up)
        let id = try store.importImage(from: photo).id
        try Data("invalid".utf8).write(to: photo)
        #expect(throws: PrivacyWallpaperStore.ImportError.invalidImage) { _ = try store.importImage(from: photo) }
        let file = try FileHandle(forWritingTo: photo)
        try file.truncate(atOffset: 101 * 1024 * 1024)
        try file.close()
        #expect(throws: PrivacyWallpaperStore.ImportError.tooLarge) { _ = try store.importImage(from: photo) }
        #expect(try store.list() == [id])
        let image = try #require(store.image(id, maxPixelSize: 32))
        #expect(image.width == 32 && image.height == 16)
    }

    @Test @MainActor func deletionOnlyChangesSelectionAfterRemovingTheCopy() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("custom", forKey: "privacyWallpaper")
        let settings = AppSettings(defaults: defaults)
        let store = PrivacyWallpaperStore(directory: root.appendingPathComponent("wallpapers"))
        let photo = root.appendingPathComponent("photo.jpg")
        try writePhoto(to: photo, orientation: .up)
        let other = try store.importImage(from: photo).id
        let legacy = store.directory.appendingPathComponent("wallpaper.png")
        try FileManager.default.copyItem(at: photo, to: legacy)
        let gallery = PrivacyWallpaperPreviews(store: store)
        try await gallery.load()
        let thumbnail = await gallery.thumbnail(for: settings.privacyWallpaper)
        #expect(thumbnail != nil && gallery.customIDs == [other, .legacy])
        try FileManager.default.removeItem(at: legacy)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: false)
        do {
            try await gallery.remove(.legacy, settings: settings)
            Issue.record("A directory must never be deleted as a wallpaper.")
        } catch is POSIXError {}
        #expect(!gallery.isBusy && gallery.customIDs == [other, .legacy])
        #expect(settings.privacyWallpaper == .custom(.legacy))
        try FileManager.default.removeItem(at: legacy)
        try FileManager.default.copyItem(at: photo, to: legacy)
        try await gallery.remove(.legacy, settings: settings)
        #expect(settings.privacyWallpaper == .automatic && gallery.customIDs == [other])
        #expect(gallery.cachedThumbnail(for: .custom(.legacy)) == nil)
        #expect(try store.list() == [other])
    }

    private func writePhoto(to url: URL, orientation: CGImagePropertyOrientation) throws {
        let context = try #require(CGContext(
            data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let image = try #require(context.makeImage())
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
    }
}
