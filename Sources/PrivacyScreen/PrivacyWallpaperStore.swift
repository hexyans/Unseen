import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One local copy, independent of the original file and excluded from preference backups.
struct PrivacyWallpaperStore: Sendable {
    static var local: Self {
        Self(directory: AppModel.resolveStorageDirectory().appendingPathComponent("PrivacyScreen", isDirectory: true))
    }

    let directory: URL
    private var file: URL { directory.appendingPathComponent("wallpaper.png") }
    var hasImage: Bool { FileManager.default.fileExists(atPath: file.path) }

    func image(maxPixelSize: Int) -> CGImage? {
        guard hasImage else { return nil }
        return PrivacyWallpaper.thumbnail(at: file, maxPixelSize: maxPixelSize)
    }

    enum ImportError: LocalizedError, Equatable {
        case invalidImage, tooLarge, encodingFailed

        var errorDescription: String? {
            switch self {
            case .invalidImage: "无法读取这张图片，请选择其他本地图片。"
            case .tooLarge: "请选择不超过 100 MB 且不超过 1 亿像素的图片。"
            case .encodingFailed: "无法保存壁纸，请尝试其他图片。"
            }
        }
    }

    /// The returned preview has already been decoded from the new file.
    @discardableResult
    func importImage(from url: URL) throws -> CGImage {
        guard url.isFileURL else { throw ImportError.invalidImage }
        let values = try FileManager.default.attributesOfItem(atPath: url.path)
        guard values[.type] as? FileAttributeType == .typeRegular, let bytes = values[.size] as? Int
        else { throw ImportError.invalidImage }
        guard bytes <= 100 * 1024 * 1024 else { throw ImportError.tooLarge }

        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = metadata[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = metadata[kCGImagePropertyPixelHeight] as? Int, height > 0
        else { throw ImportError.invalidImage }
        guard width <= 100_000_000 / height else { throw ImportError.tooLarge }
        guard let image = PrivacyWallpaper.thumbnail(from: source, maxPixelSize: 6144),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw ImportError.invalidImage }

        // Stream the oriented pixels to a sibling file without carrying over EXIF or GPS.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let staging = directory.appendingPathComponent(".\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: staging) }
        guard let output = CGImageDestinationCreateWithURL(staging as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw ImportError.encodingFailed }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output),
              let preview = PrivacyWallpaper.thumbnail(at: staging, maxPixelSize: 320),
              rename(staging.path, file.path) == 0
        else { throw ImportError.encodingFailed }
        return preview
    }
}
