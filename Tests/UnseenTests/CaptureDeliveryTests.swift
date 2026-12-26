import AppKit
import Testing
@testable import Unseen

@MainActor
final class CaptureTestPasteboard: CapturePasteboard {
    var changeCount = 0
    var acceptsFallback = false
    var acceptsText = true
    var replaced = false
    var attempts = 0
    var text: String?

    @discardableResult
    func clearContents() -> Int {
        changeCount += 1
        text = nil
        return changeCount
    }

    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
        attempts += 1
        if replaced { changeCount += 1 }
        return acceptsFallback && objects.first is NSImage
    }

    func setString(_ string: String, forType type: NSPasteboard.PasteboardType) -> Bool {
        guard acceptsText, type == .string else { return false }
        text = string
        return true
    }
}

@MainActor
struct CaptureDeliveryTests {
    private func fixture(
        _ body: @MainActor (AppSettings, CapturedScreenshot, URL) async throws -> Void
    ) async throws {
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
        try await body(settings, CapturedScreenshot(image: image, scale: 2), directory)
    }

    @Test func imageFallbackHonoursRejectionAndNewClipboardOwner() async throws {
        try await fixture { settings, shot, _ in
            let board = CaptureTestPasteboard()
            let service = CaptureDeliveryService(settings: settings, copy: { try $0.copy(to: board) })
            await #expect(throws: ScreenshotCopyFailure.self) {
                _ = try await service.deliver(shot, as: .copy)
            }
            #expect(board.attempts == 2)
            board.acceptsFallback = true
            guard case .completed = try await service.deliver(shot, as: .copy) else {
                Issue.record("a successful image fallback must count as a copy")
                return
            }
            #expect(board.attempts == 4)
            board.replaced = true
            var errors = 0
            let editor = EditorCopySession()
            let request = EditorCopySession.Request(isCurrent: { true }, render: { shot })
            await editor.start(request, using: service, onCopy: {
                Issue.record("a rejected write must not confirm the copy")
            }, onError: { error in
                #expect(error is ScreenshotCopyFailure)
                errors += 1
            }).value
            #expect(board.attempts == 5 && errors == 1)
        }
    }

    @Test func rejectedCopyRetainsSavedFileAndReportsOnlyTheCompletedDestination() async throws {
        try await fixture { settings, shot, directory in
            let board = CaptureTestPasteboard()
            let service = CaptureDeliveryService(settings: settings, copy: { try $0.copy(to: board) })
            let chosen = directory.appendingPathComponent("chosen.png")
            for action in [CaptureDelivery.save, .saveAs] {
                let result = try await service.deliver(shot, as: action, chooseDestination: { _ in chosen })
                guard case .savedWithoutCopy(let url) = result else {
                    Issue.record("must report partial success")
                    return
                }
                if action == .saveAs { #expect(url == chosen) }
                #expect(NSImage(contentsOf: url) != nil)
            }
            // Exercise both reuse of the clipboard PNG and the separate JPEG encoding.
            for format in [nil, "png", "jpg"] {
                settings.capture.instantCaptureAlsoSave = format != nil
                settings.capture.format = format ?? "png"
                do {
                    _ = try await service.deliverInstant(shot)
                    Issue.record("instant capture must not report copy success")
                } catch let error as ScreenshotCopyFailure {
                    let result = InstantCaptureResult.failure(.window, error: error)
                    #expect(!result.succeeded)
                    #expect(result.savedURL?.pathExtension == format)
                    if let url = result.savedURL { #expect(NSImage(contentsOf: url) != nil) }
                }
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 4)

            // A file cannot act as a directory. Do not claim either destination succeeded.
            settings.captureDirectoryPath = chosen.path
            do {
                _ = try await service.deliverInstant(shot)
                Issue.record("a failed extra save must not mask a rejected clipboard write")
            } catch let error as ScreenshotCopyFailure {
                #expect(error.savedURL == nil)
                #expect(NSImage(contentsOf: chosen) != nil)
            }
        }
    }

    @Test func instantKeepsClipboardOnFailureButNormalSaveOnlyCopiesAfterSuccess() async throws {
        try await fixture { settings, shot, directory in
            let blocked = directory.appendingPathComponent("file")
            try Data([42]).write(to: blocked)
            settings.captureDirectoryPath = blocked.path
            var copies: [Data] = []
            let service = CaptureDeliveryService(settings: settings, copy: { export in
                if let bytes = try? export.encodedData(format: .png) { copies.append(bytes) }
            })
            do {
                _ = try await service.deliver(shot, as: .save)
                Issue.record("save into a regular file should fail")
            } catch is CocoaError {}
            #expect(copies.isEmpty)
            let additionalSave = try await service.deliverInstant(shot)
            #expect(additionalSave == nil)
            #expect(copies.count == 1)
            settings.captureDirectoryPath = directory.path
            let url = directory.appendingPathComponent("chosen.png")
            _ = try await service.deliver(shot, as: .saveAs, chooseDestination: { _ in url })
            #expect(copies.count == 2)
            #expect(try Data(contentsOf: url) == copies.last)
            do {
                _ = try await service.deliver(shot, as: .saveAs, chooseDestination: { _ in nil })
                Issue.record("missing destination should cancel")
            } catch is SavePanelCancelled {}
            #expect(copies.count == 2)
            #expect(try Data(contentsOf: blocked) == Data([42]))
        }
    }

    @Test func missingAndRejectedPinAreBothFailures() async throws {
        try await fixture { settings, shot, _ in
            let copy: (ScreenshotExport) -> Void = { _ in Issue.record("unexpected copy") }
            let missing = CaptureDeliveryService(settings: settings, copy: copy)
            let rejected = CaptureDeliveryService(settings: settings, copy: copy, pin: { _, _ in false })
            for service in [missing, rejected] {
                do {
                    _ = try await service.deliver(shot, as: .pin)
                    Issue.record("pin failure must be reported")
                } catch CaptureError.pinFailed {}
            }
        }
    }

    @Test func ocrKeepsOriginalPixelsAndPinCentersTheDecoratedExport() async throws {
        try await fixture { settings, shot, _ in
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
            let request = OCRRequest(clipboardRevision: 12, autoCopy: true, frontmostPID: 45)
            guard case .recognize(let raw, request) = try await service.deliver(shot, as: .ocr(request)) else {
                Issue.record("OCR must receive the original screenshot")
                return
            }
            #expect(raw.image === shot.image && raw.scale == shot.scale)
            #expect(pinned == nil)
            _ = try await service.deliver(shot, as: .pin, pinFrame: frame)
            let target = try #require(pinned)
            #expect(target.size == size && target.width > frame.width)
            #expect(target.midX == frame.midX && target.midY == frame.midY)
            _ = try await service.deliver(shot, as: .pin)
            #expect(pinned == nil)
        }
    }

    @Test func saveAndInstantReusePNGAndKeepSubmissionSettings() async throws {
        try await fixture { settings, shot, directory in
            let encoder = ScreenshotEncoder()
            var requests: [ScreenshotExport.Destination] = []
            var clipboard: [Data] = []
            var fileCounts: [Int] = []
            let service = CaptureDeliveryService(settings: settings, prepare: { shot, style, destination in
                requests.append(destination)
                settings.capture.format = "jpg"
                settings.capture.saveAlsoCopy = false
                settings.capture.instantCaptureAlsoSave = false
                settings.captureDirectoryPath = directory.appendingPathComponent("changed").path
                return try await encoder.prepare(shot, decoration: style, for: destination)
            }, copy: { export in
                MainActor.assertIsolated()
                if let png = try? export.encodedData(format: .png) { clipboard.append(png) }
                fileCounts.append((try? FileManager.default.contentsOfDirectory(atPath: directory.path).count) ?? -1)
            })
            _ = try await service.deliver(shot, as: .save)
            settings.capture.format = "png"
            settings.capture.instantCaptureAlsoSave = true
            settings.captureDirectoryPath = directory.path
            let instant = try await service.deliverInstant(shot)
            #expect(requests == [.file(.png, copy: true), .clipboard])
            #expect(fileCounts == [1, 1] && clipboard.count == 2)
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            #expect(files.count == 2 && files.allSatisfy { $0.pathExtension == "png" })
            let saved = try #require(instant)
            #expect(files.contains { $0.resolvingSymlinksInPath().path == saved.resolvingSymlinksInPath().path })
            #expect(try Data(contentsOf: saved) == clipboard.last)
            for file in files {
                #expect(try Data(contentsOf: file) == clipboard.first)
            }
        }
    }

    @Test func instantJPEGRetainsClipboardTransparencyAndAppliesShadowOnce() async throws {
        try await fixture { settings, shot, _ in
            settings.capture.format = "jpg"
            settings.capture.shadowEnabled = true
            settings.capture.shadowSize = 8
            for style in [ScreenshotShadowStyle.light, .dark] {
                settings.capture.shadowStyle = style
                var png: Data?
                let service = CaptureDeliveryService(settings: settings, copy: { output in
                    png = try? output.encodedData(format: .png)
                    // Changes made after copying must not change the second destination.
                    settings.capture.shadowSize = 30
                    settings.capture.shadowStyle = style == .dark ? .light : .dark
                })
                let saved = try await service.deliverInstant(shot)
                settings.capture.shadowSize = 8
                let file = try #require(saved)
                let bitmap = try #require(NSBitmapImageRep(data: Data(contentsOf: file)))
                let copied = try #require(png.flatMap(NSBitmapImageRep.init(data:)))
                let paper = try #require(bitmap.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
                let corner = try #require(copied.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
                #expect(file.pathExtension == "jpg" && bitmap.pixelsWide == shot.image.width + 32)
                #expect(copied.pixelsWide == bitmap.pixelsWide)
                if style == .dark {
                    #expect(corner.alphaComponent == 1 && corner.brightnessComponent < 0.3)
                    #expect(paper.brightnessComponent < 0.3)
                } else {
                    #expect(corner.alphaComponent < 0.05 && paper.brightnessComponent > 0.95)
                }
            }
        }
    }

    @Test func staleOutputCannotWriteCopyOrPin() async throws {
        try await fixture { settings, shot, directory in
            let encoder = ScreenshotEncoder()
            let url = directory.appendingPathComponent("existing.png")
            let sentinel = Data([1, 2, 3])
            try sentinel.write(to: url)
            var current = true
            var encodes = 0
            let service = CaptureDeliveryService(settings: settings, prepare: { shot, style, destination in
                let result = try await encoder.prepare(shot, decoration: style, for: destination)
                encodes += 1
                current = false
                return result
            }, copy: { _ in Issue.record("stale clipboard write") }, pin: { _, _ in
                Issue.record("stale pin")
                return true
            })
            for action in [CaptureDelivery.save, .copy, .saveAs, .pin] {
                current = true
                do {
                    _ = try await service.deliver(shot, as: action, isCurrent: { current },
                                                  chooseDestination: { _ in url })
                    Issue.record("stale selection completed")
                } catch is CancellationError {}
            }
            #expect(encodes == 4)
            #expect(try Data(contentsOf: url) == sentinel)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["existing.png"])
        }
    }

    @Test func cancelledPanelAndOCRSkipEncoding() async throws {
        try await fixture { settings, shot, _ in
            let service = CaptureDeliveryService(settings: settings, prepare: { _, _, _ in
                Issue.record("unexpected encoding")
                throw CaptureError.encodingFailed
            }, copy: { _ in Issue.record("unexpected copy") })
            do {
                _ = try await service.deliver(shot, as: .saveAs, chooseDestination: { _ in nil })
                Issue.record("expected cancellation")
            } catch is SavePanelCancelled {}
            let request = OCRRequest(clipboardRevision: 12, autoCopy: true, frontmostPID: 45)
            guard case .recognize(let raw, request) = try await service.deliver(shot, as: .ocr(request)) else {
                Issue.record("missing OCR source")
                return
            }
            #expect(raw.image === shot.image)
        }
    }

    @Test func redrawingDuringEncodingSuppressesCopyAndFeedback() async throws {
        try await fixture { settings, shot, _ in
            let encoder = ScreenshotEncoder()
            let session = EditorCopySession()
            var generation = UUID()
            let original = generation
            let request = EditorCopySession.Request(isCurrent: { generation == original }, render: { shot })
            let service = CaptureDeliveryService(settings: settings, prepare: { source, style, destination in
                let bytes = try await encoder.prepare(source, decoration: style, for: destination)
                generation = UUID()
                return bytes
            }, copy: { _ in Issue.record("replaced crop reached clipboard") })
            let task = session.start(request, using: service) {
                Issue.record("replaced crop reported success")
            } onError: { _ in Issue.record("replaced crop reported failure") }
            await task.value
            #expect(original != generation)
        }
    }

    @Test func newerCopyWinsEvenWhenPreviousReadOrEncodingReturnsLate() async throws {
        try await fixture { settings, shot, _ in
            let encoder = ScreenshotEncoder()
            for duringRead in [true, false] {
                let session = EditorCopySession()
                var replacement: Task<Void, Never>?
                var copies = 0
                var notifications = 0
                @MainActor func replace() {
                    let next = EditorCopySession.Request(isCurrent: { true }, render: { shot })
                    let service = CaptureDeliveryService(settings: settings, copy: { _ in copies += 1 })
                    replacement = session.start(next, using: service) {
                        notifications += 1
                    } onError: { _ in Issue.record("replacement failed") }
                }
                let request = EditorCopySession.Request(isCurrent: { true }, render: {
                    if duringRead { replace() }
                    await Task.yield()
                    return shot
                })
                let service = CaptureDeliveryService(settings: settings, prepare: { source, style, destination in
                    #expect(!duringRead)
                    let bytes = try await encoder.prepare(source, decoration: style, for: destination)
                    replace()
                    await Task.yield()
                    return bytes
                }, copy: { _ in Issue.record("previous copy reached clipboard") })
                let old = session.start(request, using: service) {
                    Issue.record("previous copy reported success")
                } onError: { _ in Issue.record("previous copy reported failure") }
                await old.value
                let current = try #require(replacement)
                await current.value
                #expect(old.isCancelled && copies == 1 && notifications == 1)
            }
        }
    }
}
