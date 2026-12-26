import AppKit
import Testing
@testable import Unseen

@MainActor
struct ScreenshotEncodingTests {
    private func image(width: Int = 180, height: Int = 120, scale: CGFloat = 2) throws -> CapturedScreenshot {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.9, green: 0.1, blue: 0.4, alpha: 0.7)
        for y in stride(from: 0, to: height, by: 12) {
            context.fill(CGRect(x: 0, y: y, width: width - y % 73, height: 8))
        }
        return CapturedScreenshot(image: try #require(context.makeImage()), scale: scale)
    }

    @Test(arguments: [1.0, 1.5, 2.0])
    func workerPreservesLegacyBytesAndLogicalSize(_ scale: CGFloat) async throws {
        let source = try image(scale: scale)
        let encoder = ScreenshotEncoder()
        let styles: [ScreenshotDecoration] = [
            .none, .init(cornerRadius: 7, shadowSize: 5),
            .init(cornerRadius: 7, shadowSize: 5, shadowStyle: .dark)
        ]
        for style in styles {
            for format in [ScreenshotFormat.png, .jpg] {
                let prepared = try await encoder.prepare(source, decoration: style, for: .file(format, copy: true))
                let rendered = ScreenshotDecorator.render(
                    source.image, scale: scale, decoration: style, background: format == .jpg ? .white : nil
                )
                let reference = CapturedScreenshot(image: rendered, scale: scale)
                let bitmap = NSBitmapImageRep(cgImage: rendered)
                bitmap.size = reference.pointSize
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                let tiff = try #require(reference.nsImage.tiffRepresentation)
                #expect(try prepared.encodedData(format: .png) == png)
                #expect(prepared.tiff == tiff)
                #expect(prepared.shot.pointSize == reference.pointSize)
                if format == .jpg {
                    let originalJPEG = NSBitmapImageRep(cgImage: rendered)
                    originalJPEG.size = reference.pointSize
                    let jpeg = try #require(originalJPEG.representation(
                        using: .jpeg, properties: [.compressionFactor: 0.9, .fallbackBackgroundColor: NSColor.white]
                    ))
                    #expect(try prepared.encodedData(format: .jpg) == jpeg)
                }
            }
        }
    }

    @Test func onlyRequestedRepresentationsExist() async throws {
        let shot = try image()
        let encoder = ScreenshotEncoder()
        let file = try await encoder.prepare(shot, decoration: .none, for: .file(.jpg, copy: false))
        #expect(try !file.encodedData(format: .jpg).isEmpty)
        #expect(file.tiff == nil)
        #expect(throws: CaptureError.self) { _ = try file.encodedData(format: .png) }
        let pin = try await encoder.prepare(shot, decoration: .none, for: .pin)
        #expect(pin.shot.image === shot.image && pin.tiff == nil)
        #expect(throws: CaptureError.self) { _ = try pin.encodedData(format: .png) }
        #expect(throws: CaptureError.self) { _ = try pin.encodedData(format: .jpg) }
        let clipboard = try await encoder.prepare(shot, decoration: .none, for: .clipboard)
        #expect(clipboard.tiff != nil)
        #expect(try !clipboard.encodedData(format: .png).isEmpty)
        #expect(throws: CaptureError.self) { _ = try clipboard.encodedData(format: .jpg) }
    }

    @Test func mainActorProgressesDuringLongExport() async throws {
        let source = try image(width: 1600, height: 9000)
        let encoder = ScreenshotEncoder()
        var ticks = 0
        let pulse = Task { @MainActor in
            while !Task.isCancelled {
                ticks += 1
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
        defer { pulse.cancel() }
        let output = try await encoder.prepare(source, decoration: .init(cornerRadius: 12, shadowSize: 12),
                                               for: .file(.png, copy: false))
        #expect(try !output.encodedData(format: .png).isEmpty)
        #expect(ticks > 0)
    }
}
