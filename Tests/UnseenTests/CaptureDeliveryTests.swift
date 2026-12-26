import AppKit
import Testing
@testable import Unseen

@MainActor
struct CaptureDeliveryTests {
    private func fixture(_ body: (AppSettings, CapturedScreenshot, URL) throws -> Void) throws {
        let directory = try makeTestDirectory()
        let suite = "UnseenTests.delivery.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let context = try #require(CGContext(
            data: nil, width: 160, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let settings = AppSettings(defaults: defaults)
        settings.captureDirectoryPath = directory.path
        settings.capture.format = "png"
        settings.capture.saveAlsoCopy = true
        settings.capture.instantCaptureAlsoSave = true
        try body(settings, CapturedScreenshot(image: image, scale: 2), directory)
    }

    @Test func instantKeepsClipboardOnFailureButNormalSaveOnlyCopiesAfterSuccess() throws {
        try fixture { settings, shot, directory in
            let blocked = directory.appendingPathComponent("file")
            try Data([42]).write(to: blocked)
            settings.captureDirectoryPath = blocked.path
            var copies: [Data] = []
            let service = CaptureDeliveryService(settings: settings, copy: { export in
                if let bytes = try? export.encodedData(format: .png) { copies.append(bytes) }
            })
            #expect(throws: (any Error).self) { _ = try service.deliver(shot, as: .save) }
            #expect(copies.isEmpty)
            #expect(service.deliverInstant(shot) == nil)
            #expect(copies.count == 1)
            settings.captureDirectoryPath = directory.path
            let url = directory.appendingPathComponent("chosen.png")
            _ = try service.deliver(shot, as: .saveAs, chooseDestination: { _ in url })
            #expect(copies.count == 2)
            #expect(try Data(contentsOf: url) == copies.last)
            #expect(throws: SavePanelCancelled.self) {
                _ = try service.deliver(shot, as: .saveAs, chooseDestination: { _ in nil })
            }
            #expect(copies.count == 2)
            #expect(try Data(contentsOf: blocked) == Data([42]))
        }
    }

    @Test func missingAndRejectedPinAreBothFailures() throws {
        try fixture { settings, shot, _ in
            let copy: (ScreenshotExport) -> Void = { _ in Issue.record("unexpected copy") }
            let missing = CaptureDeliveryService(settings: settings, copy: copy)
            let rejected = CaptureDeliveryService(settings: settings, copy: copy, pin: { _, _ in false })
            for service in [missing, rejected] {
                do {
                    _ = try service.deliver(shot, as: .pin)
                    Issue.record("pin failure must be reported")
                } catch CaptureError.pinFailed {}
            }
        }
    }

    @Test func ocrKeepsOriginalPixelsAndPinCentersTheDecoratedExport() throws {
        try fixture { settings, shot, _ in
            settings.capture.shadowEnabled = true
            settings.capture.shadowSize = 12
            let frame = CGRect(origin: CGPoint(x: -125, y: 30), size: shot.pointSize)
            var pinned: CGRect?
            var size: CGSize?
            let service = CaptureDeliveryService(settings: settings, copy: { _ in Issue.record("unexpected copy") },
                                                 pin: { image, target in
                size = image.size
                pinned = target
                return true
            })
            guard case .recognize(let raw) = try service.deliver(shot, as: .ocr) else {
                Issue.record("OCR must receive the original screenshot")
                return
            }
            #expect(raw.image === shot.image && raw.scale == shot.scale)
            #expect(pinned == nil)
            _ = try service.deliver(shot, as: .pin, pinFrame: frame)
            let target = try #require(pinned)
            #expect(target.size == size && target.width > frame.width)
            #expect(target.midX == frame.midX && target.midY == frame.midY)
            _ = try service.deliver(shot, as: .pin)
            #expect(pinned == nil)
        }
    }
}
