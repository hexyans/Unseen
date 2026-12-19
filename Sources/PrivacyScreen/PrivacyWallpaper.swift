import CoreGraphics
import Foundation
import ImageIO

enum PrivacyWallpaper: String, CaseIterable, Sendable {
    case automatic, portrait, wide, standard, custom

    var title: String {
        switch self {
        case .automatic: "自动适配"
        case .portrait: "竖屏 9:16"
        case .wide: "宽屏 16:9"
        case .standard: "横屏 16:10"
        case .custom: "自定义"
        }
    }

    func resolved(for size: CGSize) -> Self {
        guard self == .automatic else { return self }
        if size.width < size.height { return .portrait }
        let midpoint: CGFloat = (16.0 / 9 + 16.0 / 10) / 2
        return size.width > midpoint * size.height ? .wide : .standard
    }

    // The install and release scripts place the PNGs directly in Contents/Resources.
    // Only command-line builds and tests use SwiftPM's separate resource bundle.
    func image(for size: CGSize, maxPixelSize: Int) -> CGImage? {
        guard maxPixelSize > 0 else { return nil }
        if self == .custom { return PrivacyWallpaperStore.local.image(maxPixelSize: maxPixelSize) }
        let packaged = Bundle.main.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL"
        let bundle = packaged ? Bundle.main : Bundle.module
        let name = resolved(for: size).rawValue
        guard let url = bundle.url(forResource: name, withExtension: "png", subdirectory: "PrivacyWallpapers")
        else { return nil }
        return Self.thumbnail(at: url, maxPixelSize: maxPixelSize)
    }

    static func thumbnail(at url: URL, maxPixelSize: Int) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard maxPixelSize > 0, let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        return thumbnail(from: source, maxPixelSize: maxPixelSize)
    }

    static func thumbnail(from source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        // The originals are 11,520 pixels on the long edge, even for tiny settings previews.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
