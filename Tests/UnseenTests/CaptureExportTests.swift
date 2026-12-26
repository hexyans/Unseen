import AppKit
import Testing
@testable import Unseen

struct CaptureExportTests {
    @MainActor private func testShot() throws -> CapturedScreenshot {
        let canvas = try #require(CGContext(
            data: nil, width: 96, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        canvas.setFillColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 48, height: 64))
        return CapturedScreenshot(image: try #require(canvas.makeImage()), scale: 2)
    }

    @MainActor @Test(arguments: ["png", "JPG", "unknown"])
    func writesRetinaPixelsAndLogicalSize(_ format: String) async throws {
        let folder = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let shot = try testShot()
        let jpeg = format == "JPG"
        let ext = jpeg ? "jpg" : "png"
        let url = try await CaptureCoordinator.saveNewScreenshot(
            shot, in: folder, format: format, timestamp: "20260101-123456"
        )
        #expect(url.lastPathComponent == "截图-20260101-123456.\(ext)")
        let bytes = try Data(contentsOf: url)
        #expect(bytes.starts(with: jpeg ? [0xff, 0xd8] : [0x89, 0x50, 0x4e, 0x47]))
        let image = try #require(NSBitmapImageRep(data: bytes))
        #expect(image.pixelsWide == 96)
        #expect(image.pixelsHigh == 64)
        #expect(abs(image.size.width - 48) < 0.02)
        #expect(abs(image.size.height - 32) < 0.02)
        let corner = try #require(image.colorAt(x: 92, y: 32)?.usingColorSpace(.deviceRGB))
        if jpeg {
            #expect(corner.redComponent > 0.95)
            #expect(corner.greenComponent > 0.95)
            #expect(corner.blueComponent > 0.95)
        } else {
            #expect(corner.alphaComponent == 0)
        }

        let nested = folder.appendingPathComponent("subfolder/image.\(ext)")
        try await CaptureCoordinator.writeScreenshot(shot, to: nested, format: format)
        #expect(try Data(contentsOf: nested) == bytes)
    }

    @MainActor @Test func darkShadowAddsACharcoalBackdropAndKeepsTheSourcePixels() throws {
        let shot = try testShot()
        let style = ScreenshotDecoration(cornerRadius: 12, shadowSize: 12, shadowStyle: .dark)
        let pad = Int(ScreenshotDecorator.padding(for: style, scale: shot.scale))
        for background: NSColor? in [nil, .white] {
            let result = ScreenshotDecorator.render(shot.image, scale: shot.scale, decoration: style, background: background)
            #expect(result.width == shot.image.width + 2 * pad)
            #expect(result.height == shot.image.height + 2 * pad)
            let bitmap = NSBitmapImageRep(cgImage: result)
            func sample(_ x: Int) throws -> NSColor {
                try #require(bitmap.colorAt(x: x, y: result.height / 2)?.usingColorSpace(.sRGB))
            }
            let outer = try sample(1)
            let edge = try sample(pad - 1)
            #expect(outer.alphaComponent == 1)
            #expect(outer.brightnessComponent < 0.3)
            #expect(edge.brightnessComponent + 0.02 < outer.brightnessComponent)
            let content = try sample(pad + 24)
            #expect(content.redComponent > 0.7 && content.greenComponent < 0.3)
        }
    }

    @MainActor @Test func darkStyleWithoutAShadowPreservesTransparentCorners() throws {
        let shot = try testShot()
        let style = ScreenshotDecoration(cornerRadius: 12, shadowStyle: .dark)
        let result = ScreenshotDecorator.render(shot.image, scale: shot.scale, decoration: style)
        #expect(result.width == shot.image.width && result.height == shot.image.height)
        #expect(NSBitmapImageRep(cgImage: result).colorAt(x: 0, y: 0)?.alphaComponent == 0)
    }

    @MainActor @Test func rapidCapturesPreserveOldFilesAndCleanUpTemporaryFiles() async throws {
        let folder = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let shot = try testShot()
        let existing = folder.appendingPathComponent("截图-test.png")
        try Data([1]).write(to: existing)
        for index in 2...4 {
            let url = try await CaptureCoordinator.saveNewScreenshot(shot, in: folder, format: "png", timestamp: "test")
            #expect(url.lastPathComponent == "截图-test-\(index).png")
        }
        do {
            _ = try await CaptureCoordinator.saveNewScreenshot(shot, in: existing, format: "png")
            Issue.record("a regular file cannot be a destination folder")
        } catch is CocoaError {}
        #expect(try Data(contentsOf: existing) == Data([1]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 4)
    }

    @Test func simultaneousRecordingExportsRetainEveryPayload() async throws {
        let folder = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date(timeIntervalSince1970: 1_760_000_000)
        let files = (0..<16).map { _ in RecordingFile(directory: folder, date: date, format: .mp4) }
        for (index, file) in files.enumerated() {
            try Data([UInt8(index)]).write(to: file.workingURL)
        }
        let urls = try await withThrowingTaskGroup(of: URL.self) { group in
            for file in files {
                group.addTask { try file.publish() }
            }
            var results: [URL] = []
            for try await result in group { results.append(result) }
            return results
        }
        #expect(Set(urls).count == files.count)
        let payloads = try urls.map { try Data(contentsOf: $0) }
        #expect(Set(payloads) == Set(files.indices.map { Data([UInt8($0)]) }))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == files.count)
    }
}
