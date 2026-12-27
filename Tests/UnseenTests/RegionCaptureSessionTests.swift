import AppKit
import Testing
@testable import Unseen

@MainActor
struct RegionCaptureSessionTests {
    private final class Surface: RegionCaptureSurface {
        var active = true
        var recovery: CapturedScreenshot?
        var reads = 0
        var restores = 0
        var closes = 0
        var didRead: (() -> Void)?

        func pixelsForRegionDelivery(_ rect: CGRect, snapshot: CapturedScreenshot?) async throws -> CapturedScreenshot {
            reads += 1
            await Task.yield()
            didRead?()
            if let recovery { return recovery }
            guard let snapshot else { throw CaptureError.noDisplay }
            return snapshot
        }

        func restoreRegionEditing() { restores += 1 }
        func close() { closes += 1 }
    }

    private let frame = CGRect(x: -17, y: 45, width: 20, height: 40)
    private func screenshot() throws -> CapturedScreenshot {
        let bitmap = try #require(CGContext(
            data: nil, width: 40, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return CapturedScreenshot(image: try #require(bitmap.makeImage()), scale: 2, contour: .nativeWindow)
    }

    @Test func privacyMasksRequireTheReviewedFrameEvenWhenRecoveryWouldSucceed() async throws {
        let surface = Surface()
        let session = RegionCaptureSession(surface: surface, isCurrent: { surface.active })
        let frameAtReview = try screenshot()
        let live = CapturedScreenshot(image: try screenshot().image, scale: 1)
        surface.recovery = live
        let masks: [Annotation] = [.privacyMask([CGRect(x: 0.2, y: 0.3, width: 0.5, height: 0.4)])]
        var message = ""
        let missing = await session.confirm(frame, annotations: masks, snapshot: nil) { _ in
            Issue.record("must not deliver a different frame under a privacy mask")
        } onError: { message = $0.localizedDescription }
        #expect(missing == .resumed && surface.restores == 1 && surface.closes == 0)
        #expect(message.contains("重新截图") && surface.reads == 0)
        let reviewed = await session.confirm(frame, annotations: masks, snapshot: frameAtReview) { shot in
            #expect(shot.scale == frameAtReview.scale && shot.contour == frameAtReview.contour)
        } onError: { _ in Issue.record("reviewed frame should work") }
        #expect(reviewed == .delivered && surface.reads == 0)
        let ordinary = await session.confirm(frame, annotations: [], snapshot: nil) { shot in
            #expect(shot.image === live.image)
        } onError: { _ in Issue.record("ordinary captures may still recover") }
        #expect(ordinary == .delivered && surface.reads == 1)
    }

    @Test func copyAndKeepUsesOnlyThePreviewOfTheSameSelection() async throws {
        let recovered = try screenshot()
        let stale = CaptureOverlayController.previewFrame(
            for: frame.offsetBy(dx: 1, dy: 0), recovered: (frame, recovered), crop: nil)
        let exact = CaptureOverlayController.previewFrame(for: frame, recovered: (frame, recovered), crop: nil)
        let masks: [Annotation] = [.privacyMask([CGRect(x: 0.2, y: 0.1, width: 0.5, height: 0.3)])]
        var liveReads = 0
        func prepare(_ snapshot: CapturedScreenshot?) async throws -> CapturedScreenshot {
            try await RegionCaptureSession.pixels(snapshot: snapshot, annotations: masks) {
                liveReads += 1
                return recovered
            }
        }
        do {
            _ = try await prepare(stale)
            Issue.record("stale recovery must be refused")
        } catch is MissingPrivacyPreview {}
        let accepted = try await prepare(exact)
        #expect(accepted.image === recovered.image && liveReads == 0)
        let other = try screenshot()
        let cropped = CaptureOverlayController.previewFrame(
            for: frame.offsetBy(dx: 1, dy: 0), recovered: (frame, recovered), crop: other)
        #expect(cropped != nil && cropped?.image !== recovered.image)
    }

    @Test func latePixelsOrDeliveryCannotFinishADifferentSelection() async throws {
        let surface = Surface()
        let session = RegionCaptureSession(surface: surface, isCurrent: { surface.active })
        let shot = try screenshot()
        surface.didRead = { [weak surface] in surface?.active = false }
        let first = await session.confirm(frame, annotations: [], snapshot: shot) { _ in
            Issue.record("old pixels should never be delivered")
        } onError: { _ in Issue.record("unexpected error") }
        #expect(first == .abandoned)
        surface.didRead = nil
        surface.active = true
        let second = await session.confirm(frame, annotations: [], snapshot: shot) { _ in
            surface.active = false
        } onError: { _ in Issue.record("unexpected error") }
        #expect(second == .abandoned && surface.closes == 0 && surface.restores == 0)
    }

    @Test func readAndDeliveryFailureRestoreEditingThenSuccessClosesOnce() async throws {
        let surface = Surface()
        let session = RegionCaptureSession(surface: surface, isCurrent: { surface.active })
        let shot = try screenshot()
        var errors = 0
        let read = await session.confirm(frame, annotations: [], snapshot: nil) { _ in
            Issue.record("missing pixels")
        } onError: { _ in errors += 1 }
        #expect(read == .resumed && surface.restores == 1)
        let failed = await session.confirm(frame, annotations: [], snapshot: shot) { _ in
            throw CaptureError.encodingFailed
        } onError: { _ in errors += 1 }
        #expect(failed == .resumed && surface.restores == 2 && errors == 2 && surface.closes == 0)
        let success = await session.confirm(frame, annotations: [], snapshot: shot) { output in
            #expect(output.image === shot.image && output.scale == 2 && output.contour == .nativeWindow)
        } onError: { _ in Issue.record("unexpected error") }
        #expect(success == .delivered && surface.closes == 1 && surface.reads == 3)
    }

    @Test func retryAfterSaveAsCancellationUsesRevisedAnnotations() async throws {
        let surface = Surface()
        let session = RegionCaptureSession(surface: surface, isCurrent: { surface.active })
        let source = try screenshot()
        var line = Annotation(tool: .line, points: [
            CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.8, y: 0.5)
        ], color: .red, lineWidth: 4)
        func center(_ shot: CapturedScreenshot) throws -> NSColor {
            let bitmap = NSBitmapImageRep(cgImage: shot.image)
            return try #require(bitmap.colorAt(x: 20, y: 40)?.usingColorSpace(.sRGB))
        }
        let cancelled = await session.confirm(frame, annotations: [line], snapshot: source) { shot in
            let first = try center(shot)
            #expect(first.redComponent > 0.9)
            throw SavePanelCancelled()
        } onError: { error in
            #expect(error is SavePanelCancelled)
        }
        #expect(cancelled == .resumed && surface.restores == 1 && surface.closes == 0)
        line.color = .blue
        let retried = await session.confirm(frame, annotations: [line], snapshot: source) { shot in
            let revised = try center(shot)
            #expect(revised.blueComponent > 0.9)
            #expect(shot.scale == source.scale && shot.contour == .nativeWindow)
        } onError: { _ in Issue.record("unexpected save error") }
        #expect(retried == .delivered && surface.closes == 1)
        #expect(try center(source).alphaComponent == 0)
    }

    @Test func replacementWhileReportingErrorDoesNotReopenEditor() async {
        let surface = Surface()
        let session = RegionCaptureSession(surface: surface, isCurrent: { surface.active })
        let result = await session.confirm(frame, annotations: [], snapshot: nil) { _ in
            Issue.record("missing pixels")
        } onError: { _ in surface.active = false }
        #expect(result == .abandoned && surface.restores == 0 && surface.closes == 0)
    }

    @Test func confirmedWindowsReuseFrozenPixelsOnlyForMatchingTargets() async throws {
        let shot = try screenshot()
        let single = DirectCaptureSession.window(20, snapshot: shot)
        let copy = try await single.capture(includeCursor: { false }) { _, _ in
            Issue.record("frozen single window must not be sampled again")
            return shot
        }
        #expect(copy.shot.image === shot.image && copy.shot.contour == .nativeWindow)
        let second = frame.offsetBy(dx: 20, dy: 0)
        let third = frame.offsetBy(dx: 40, dy: 0)
        let frozen = FrozenWindow(id: 20, frame: frame, shot: shot)
        let windows = DirectCaptureSession.windows([(10, second), (20, frame), (30, third)], snapshot: frozen)
        var reads: [CGWindowID] = []
        let result = try await windows.capture(includeCursor: { true }) { id, cursor in
            #expect(cursor)
            reads.append(id)
            return shot
        }
        #expect(reads == [10, 30])
        #expect(result.frame == frame.union(third) && result.shot.scale == 2)
        #expect(result.shot.image.width == 120 && result.shot.image.height == 80)
    }

    @Test func mixedScaleWindowOverlapFollowsSelectionOrder() async throws {
        func solid(_ color: CGColor, scale: Int) throws -> CapturedScreenshot {
            let context = try #require(CGContext(
                data: nil, width: 100 * scale, height: 60 * scale, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
            return CapturedScreenshot(image: try #require(context.makeImage()), scale: CGFloat(scale))
        }
        let red = try solid(NSColor.red.cgColor, scale: 2)
        let blue = try solid(NSColor.blue.cgColor, scale: 1)
        let first = (CGWindowID(10), CGRect(x: -45, y: -10, width: 100, height: 60))
        let second = (CGWindowID(20), CGRect(x: -10, y: 0, width: 100, height: 60))
        for order in [[first, second], [second, first]] {
            let frozen = FrozenWindow(id: first.0, frame: first.1, shot: red)
            let session = DirectCaptureSession.windows(order, snapshot: frozen)
            let result = try await session.capture(includeCursor: { false }) { id, _ in
                #expect(id == second.0)
                return blue
            }
            #expect(result.frame == first.1.union(second.1) && result.shot.scale == 2)
            let bitmap = NSBitmapImageRep(cgImage: result.shot.image)
            #expect(bitmap.pixelsWide == 270 && bitmap.pixelsHigh == 140)
            let overlap = try #require(bitmap.colorAt(x: 120, y: 60)?.usingColorSpace(.sRGB))
            if order.last?.0 == second.0 {
                #expect(overlap.blueComponent > 0.9 && overlap.redComponent < 0.1)
            } else {
                #expect(overlap.redComponent > 0.9 && overlap.blueComponent < 0.1)
            }
        }
    }
}
