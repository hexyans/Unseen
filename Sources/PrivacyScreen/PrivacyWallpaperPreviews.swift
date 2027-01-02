import CoreGraphics
import Foundation
import Observation

/// The built-in set is small and fixed. Load custom thumbnails as their rows
/// appear and bound the cache independently of the number of imported photos.
@MainActor @Observable
final class PrivacyWallpaperPreviews {
    #if UNSEEN_SELFTEST
    static let shared = PrivacyWallpaperPreviews(store: OverlaySelfTest.isRequested ? nil : .local)
    #else
    static let shared = PrivacyWallpaperPreviews(store: .local)
    #endif
    private let store: PrivacyWallpaperStore?
    private let thumbnails = NSCache<NSString, CGImage>()
    private(set) var images: [PrivacyWallpaper: CGImage] = [:]
    private(set) var customIDs: [PrivacyWallpaperID] = []
    private(set) var isBusy = false
    private(set) var progress: String?

    init(store: PrivacyWallpaperStore?) {
        self.store = store
        thumbnails.countLimit = 48
    }

    func load() async throws {
        if let store, !isBusy {
            isBusy = true
            defer { isBusy = false }
            customIDs = try await Task.detached(priority: .userInitiated) { try store.list() }.value
        }
        for choice in PrivacyWallpaper.presets where choice != .automatic && images[choice] == nil {
            guard !Task.isCancelled else { return }
            images[choice] = await image(for: choice, maxPixelSize: 320)
        }
    }

    func image(for choice: PrivacyWallpaper, maxPixelSize: Int) async -> CGImage? {
        await Task.detached(priority: .utility) { [store] in
            if let id = choice.customID { return store?.image(id, maxPixelSize: maxPixelSize) }
            return choice.image(for: CGSize(width: 320, height: 180), maxPixelSize: maxPixelSize)
        }.value
    }

    func cachedThumbnail(for choice: PrivacyWallpaper) -> CGImage? {
        images[choice] ?? thumbnails.object(forKey: choice.rawValue as NSString)
    }

    func thumbnail(for choice: PrivacyWallpaper) async -> CGImage? {
        if let cached = cachedThumbnail(for: choice) { return cached }
        guard let id = choice.customID, let image = await image(for: choice, maxPixelSize: 320),
              !Task.isCancelled, customIDs.contains(id) else { return nil }
        thumbnails.setObject(image, forKey: choice.rawValue as NSString)
        return image
    }

    func importImages(from urls: [URL], settings: AppSettings) async -> [String] {
        guard let store, !isBusy else { return ["请稍后再试。"] }
        isBusy = true
        defer { isBusy = false; progress = nil }
        var failures: [String] = []
        var added: [PrivacyWallpaperID] = []
        // Newest first on disk. Write in reverse so the first selected file
        // stays at the front. Decode only one full-size image at a time.
        for (index, url) in urls.reversed().enumerated() {
            progress = "导入中 \(index + 1)/\(urls.count)"
            do {
                let copy = try await Task.detached(priority: .userInitiated) {
                    try autoreleasepool { try store.importImage(from: url) }
                }.value
                added.append(copy.id)
                thumbnails.setObject(copy.preview, forKey: PrivacyWallpaper.custom(copy.id).rawValue as NSString)
            } catch {
                failures.append("\(url.lastPathComponent) · \(error.localizedDescription)")
            }
        }
        if let first = added.last {
            customIDs.insert(contentsOf: added.reversed(), at: 0)
            settings.privacy.wallpaper = .custom(first)
        }
        return failures
    }

    func remove(_ id: PrivacyWallpaperID, settings: AppSettings) async throws {
        guard let store, !isBusy else { throw CocoaError(.fileWriteUnknown) }
        isBusy = true
        defer { isBusy = false }
        try await Task.detached(priority: .userInitiated) { try store.remove(id) }.value
        if settings.privacy.wallpaper == .custom(id) { settings.privacy.wallpaper = .automatic }
        customIDs.removeAll { $0 == id }
        thumbnails.removeObject(forKey: PrivacyWallpaper.custom(id).rawValue as NSString)
    }
}
