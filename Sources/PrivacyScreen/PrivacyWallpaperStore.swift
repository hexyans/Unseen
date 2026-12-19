import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PrivacyWallpaperID: Hashable, Sendable {
    case legacy
    case imported(UUID)

    fileprivate var fileName: String {
        switch self {
        case .legacy: "wallpaper.png"
        case let .imported(id): "wallpaper-\(id.uuidString).png"
        }
    }

    fileprivate init?(fileName: String) {
        if fileName == Self.legacy.fileName {
            self = .legacy
            return
        }
        let token = fileName.dropFirst("wallpaper-".count).dropLast(".png".count)
        guard let id = UUID(uuidString: String(token)), Self.imported(id).fileName == fileName else { return nil }
        self = .imported(id)
    }
}

/// Local copies are independent of their originals and excluded from preference backups.
struct PrivacyWallpaperStore: Sendable {
    static var local: Self {
        Self(directory: AppModel.resolveStorageDirectory().appendingPathComponent("PrivacyScreen", isDirectory: true))
    }

    let directory: URL

    private func file(_ id: PrivacyWallpaperID) -> URL {
        directory.appendingPathComponent(id.fileName, isDirectory: false)
    }

    private func attributes(of url: URL) throws -> [FileAttributeKey: Any]? {
        do {
            return try FileManager.default.attributesOfItem(atPath: url.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private func hasDirectory() throws -> Bool {
        guard let values = try attributes(of: directory) else { return false }
        guard values[.type] as? FileAttributeType == .typeDirectory else { throw POSIXError(.ENOTDIR) }
        return true
    }

    func list() throws -> [PrivacyWallpaperID] {
        guard try hasDirectory() else { return [] }
        var copies: [(id: PrivacyWallpaperID, created: Date)] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
            guard let id = PrivacyWallpaperID(fileName: name),
                  let values = try attributes(of: file(id)),
                  values[.type] as? FileAttributeType == .typeRegular else { continue }
            copies.append((id, values[.creationDate] as? Date ?? .distantPast))
        }
        return copies.sorted {
            if $0.id == .legacy { return false }
            if $1.id == .legacy { return true }
            if $0.created != $1.created { return $0.created > $1.created }
            return $0.id.fileName < $1.id.fileName
        }.map(\.id)
    }

    func image(_ id: PrivacyWallpaperID, maxPixelSize: Int) -> CGImage? {
        guard (try? hasDirectory()) == true,
              let values = try? attributes(of: file(id)),
              values[.type] as? FileAttributeType == .typeRegular else { return nil }
        return PrivacyWallpaper.thumbnail(at: file(id), maxPixelSize: maxPixelSize)
    }

    func remove(_ id: PrivacyWallpaperID) throws {
        guard try hasDirectory(), let values = try attributes(of: file(id)) else { return }
        guard values[.type] as? FileAttributeType == .typeRegular else { throw POSIXError(.EINVAL) }
        // Never recurse, even if the file is replaced by a directory after validation.
        guard unlink(file(id).path) == 0 || errno == ENOENT else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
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
    func importImage(from url: URL) throws -> (id: PrivacyWallpaperID, preview: CGImage) {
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
        if try !hasDirectory() {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        let id = PrivacyWallpaperID.imported(UUID())
        let staging = directory.appendingPathComponent(".\(UUID()).png")
        defer { _ = unlink(staging.path) }
        guard let output = CGImageDestinationCreateWithURL(staging as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw ImportError.encodingFailed }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output),
              let preview = PrivacyWallpaper.thumbnail(at: staging, maxPixelSize: 320),
              renamex_np(staging.path, file(id).path, UInt32(RENAME_EXCL)) == 0
        else { throw ImportError.encodingFailed }
        return (id, preview)
    }
}
