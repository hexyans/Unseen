import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Unseen

struct PrivacyWallpaperTests {
    @Test func automaticChoosesForEachDisplayWhileManualSelectionStaysFixed() {
        let portrait = CGSize(width: 1080, height: 1920)
        let wide = CGSize(width: 1920, height: 1080)
        let notebook = CGSize(width: 1512, height: 982)
        #expect(PrivacyWallpaper.automatic.resolved(for: portrait) == .portrait)
        #expect(PrivacyWallpaper.automatic.resolved(for: wide) == .wide)
        #expect(PrivacyWallpaper.automatic.resolved(for: notebook) == .standard)
        #expect(PrivacyWallpaper.wide.resolved(for: portrait) == .wide)
        #expect(PrivacyWallpaper.custom.resolved(for: wide) == .custom)
    }

    @Test func bundledImagesHaveExpectedOrientationAndDecodeAtPreviewSize() throws {
        for size in [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90), CGSize(width: 160, height: 100)] {
            let image = try #require(PrivacyWallpaper.automatic.image(for: size, maxPixelSize: 160))
            #expect(image.width == Int(size.width))
            #expect(image.height == Int(size.height))
        }
    }

    @Test func importedPhotoIsOrientedAndSurvivesSourceRemovalAndReplacement() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("wallpapers")
        let store = PrivacyWallpaperStore(directory: directory)
        #expect(!store.hasImage)
        #expect(store.image(maxPixelSize: 32) == nil)
        let photo = root.appendingPathComponent("photo.jpg")
        try writePhoto(to: photo, orientation: .right)
        let preview = try store.importImage(from: photo)
        #expect(preview.width * 2 == preview.height && preview.height <= 320)
        try FileManager.default.removeItem(at: photo)
        let reopened = PrivacyWallpaperStore(directory: directory)
        #expect(reopened.hasImage)
        let portrait = try #require(reopened.image(maxPixelSize: 32))
        #expect(portrait.width == 16 && portrait.height == 32)
        try writePhoto(to: photo, orientation: .up)
        try reopened.importImage(from: photo)
        let landscape = try #require(store.image(maxPixelSize: 32))
        #expect(landscape.width == 32 && landscape.height == 16)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 1)
    }

    @Test @MainActor func customPreviewUpdatesOnlyOnSuccessfulReplacement() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrivacyWallpaperStore(directory: root.appendingPathComponent("wallpapers"))
        let previews = PrivacyWallpaperPreviews(store: store)
        let photo = root.appendingPathComponent("photo.jpg")
        try writePhoto(to: photo, orientation: .right)
        try await previews.importImage(from: photo)
        let first = try #require(previews.images[.custom])
        #expect(first.height > first.width && !previews.isImporting)
        try Data("invalid".utf8).write(to: photo)
        do {
            try await previews.importImage(from: photo)
            Issue.record("Invalid replacement accepted")
        } catch PrivacyWallpaperStore.ImportError.invalidImage {}
        #expect(previews.images[.custom] === first && !previews.isImporting)
        try writePhoto(to: photo, orientation: .up)
        try await previews.importImage(from: photo)
        try FileManager.default.removeItem(at: photo)
        let current = try #require(previews.images[.custom])
        let expanded = await previews.image(for: .custom, maxPixelSize: 2048)
        #expect(current.width > current.height && expanded?.width == 64 && expanded?.height == 32)
    }

    @Test func rejectedImportsKeepPreviousWallpaper() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrivacyWallpaperStore(directory: root.appendingPathComponent("wallpapers"))
        let photo = root.appendingPathComponent("photo.jpg")
        try writePhoto(to: photo, orientation: .up)
        try store.importImage(from: photo)
        try Data("invalid".utf8).write(to: photo)
        #expect(throws: PrivacyWallpaperStore.ImportError.invalidImage) { _ = try store.importImage(from: photo) }
        let file = try FileHandle(forWritingTo: photo)
        try file.truncate(atOffset: 101 * 1024 * 1024)
        try file.close()
        #expect(throws: PrivacyWallpaperStore.ImportError.tooLarge) { _ = try store.importImage(from: photo) }
        let image = try #require(store.image(maxPixelSize: 32))
        #expect(image.width == 32 && image.height == 16)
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
