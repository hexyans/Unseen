import AppKit
import ScreenCaptureKit
import Testing
@testable import Unseen

@MainActor
struct WindowCaptureTests {
    @Test(arguments: [1.0, 1.5, 2.0], [false, true])
    func isolatedWindowKeepsItsScaleAndTransparency(scale: CGFloat, cursor: Bool) throws {
        let config = try ScreenCapture.windowConfiguration(size: CGSize(width: 301, height: 203),
                                                          scale: scale, includeCursor: cursor)
        #expect(config.width == Int((301 * scale).rounded()))
        #expect(config.height == Int((203 * scale).rounded()))
        #expect(config.showsCursor == cursor)
        #expect(config.pixelFormat == kCVPixelFormatType_32BGRA)
        #expect(config.backgroundColor.alpha == 0)
        #expect(!config.shouldBeOpaque)
        #expect(config.ignoreShadowsSingleWindow)
        #expect(config.ignoreGlobalClipSingleWindow)
        #expect(config.captureResolution == .best)
        if #available(macOS 14.2, *) { #expect(!config.includeChildWindows) }
    }

    @Test func invalidGeometryDoesNotStartCapture() {
        let valid = CGSize(width: 4, height: 2)
        let invalid: [(CGSize, CGFloat)] = [
            (.zero, 1), (CGSize(width: -1, height: 2), 2), (CGSize(width: CGFloat.infinity, height: 4), 2),
            (valid, 0), (valid, .nan), (valid, .greatestFiniteMagnitude)
        ]
        for (size, scale) in invalid {
            #expect(throws: CaptureError.self) {
                try ScreenCapture.windowConfiguration(size: size, scale: scale, includeCursor: false)
            }
        }
    }

    @Test func exactCursorlessWindowKeepsSquareCorners() throws {
        let context = try #require(CGContext(data: nil, width: 48, height: 32, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
        let image = try #require(context.makeImage())
        let config = try ScreenCapture.windowConfiguration(size: CGSize(width: 24, height: 16),
                                                          scale: 2, includeCursor: false)
        #expect(config.width == image.width && config.height == image.height)
        let contour = ScreenCapture.windowContour(for: image, configuration: config)
        let style = ScreenshotDecorator.exportStyle(ScreenshotDecoration(cornerRadius: 8), for: contour)
        #expect(style.cornerRadius == 0)
        config.width += 1
        #expect(ScreenCapture.windowContour(for: image, configuration: config) == .nativeWindow)
        config.height += 2
        #expect(ScreenCapture.windowContour(for: image, configuration: config) == .windowFromDisplay)
        config.height -= 2
        config.showsCursor = true
        #expect(ScreenCapture.windowContour(for: image, configuration: config) == .windowFromDisplay)
    }

    @Test func transparentCornerAndFrozenWindowEdges() throws {
        let context = try #require(CGContext(data: nil, width: 48, height: 32, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                                | CGBitmapInfo.byteOrder32Little.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
        let opaque = try #require(context.makeImage())
        #expect(ScreenCapture.windowContour(for: opaque) == .windowFromDisplay)
        context.clear(CGRect(x: 47, y: 31, width: 1, height: 1))
        let image = try #require(context.makeImage())
        let shot = CapturedScreenshot(image: image, scale: 2, contour: ScreenCapture.windowContour(for: image))
        #expect(shot.contour == .nativeWindow)
        let frame = CGRect(origin: CGPoint(x: -12, y: 30), size: shot.pointSize)
        let frozen = FrozenWindow(id: 11, frame: frame, shot: shot)
        #expect(frozen.image(for: 11, in: frame.offsetBy(dx: 0.5, dy: 0))?.image === image)
        #expect(frozen.image(for: 11, in: frame.offsetBy(dx: 1, dy: 0)) == nil)
        #expect(frozen.image(for: 12, in: frame) == nil)
    }
}
