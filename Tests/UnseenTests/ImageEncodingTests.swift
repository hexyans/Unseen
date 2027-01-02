import AppKit
import CoreGraphics
import ImageIO
import Testing
@testable import Unseen

struct ImageEncodingTests {
    private func makeCGImage(width: Int, height: Int, alpha: UInt8) throws -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for index in stride(from: 0, to: bytes.count, by: 4) {
            bytes[index] = alpha
            bytes[index + 1] = 0
            bytes[index + 2] = 0
            bytes[index + 3] = alpha
        }
        let data = Data(bytes)
        let provider = try #require(CGDataProvider(data: data as CFData))
        return try #require(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
    }

    @Test func pngDataPreservesSizeAndAlpha() throws {
        let cg = try makeCGImage(width: 24, height: 12, alpha: 128)
        let image = NSImage(cgImage: cg, size: NSSize(width: 12, height: 6))
        let encoded = try #require(ImageEncoding.pngData(from: image))
        let source = try #require(CGImageSourceCreateWithData(encoded as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(decoded.width == 24)
        #expect(decoded.height == 12)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(decoded, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(pixel[3] == 128)
    }

    @Test func thumbnailScalesLargeImagesAndKeepsSmallPNGsVerbatim() throws {
        let small = try #require(ImageEncoding.pngData(from: try makeCGImage(width: 80, height: 40, alpha: 255)))
        #expect(ImageEncoding.thumbnailPNG(from: small, maxPixel: 160) == small)

        let large = try #require(ImageEncoding.pngData(from: try makeCGImage(width: 400, height: 200, alpha: 255)))
        let thumbnail = try #require(ImageEncoding.thumbnailPNG(from: large, maxPixel: 160))
        let source = try #require(CGImageSourceCreateWithData(thumbnail as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(decoded.width == 160)
        #expect(decoded.height == 80)

        #expect(ImageEncoding.thumbnailPNG(from: Data("not-an-image".utf8), maxPixel: 160) == nil)
        #expect(ImageEncoding.thumbnailPNG(from: small, maxPixel: 0) == nil)
    }

    @Test func pngDataWritesDPIMetadataAndRejectsCorruptData() throws {
        let cg = try makeCGImage(width: 20, height: 10, alpha: 255)
        let data = try #require(ImageEncoding.pngData(from: cg, dpiScale: 2))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect((props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue == 144)
        #expect((props[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue == 144)
        #expect(ImageEncoding.pngData(fromImageData: Data("corrupt".utf8)) == nil)
    }
}
