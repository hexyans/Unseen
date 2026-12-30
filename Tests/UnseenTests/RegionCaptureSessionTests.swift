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
        var readPixels: (() async throws -> CapturedScreenshot)?

        func pixelsForRegionDelivery(_ rect: CGRect, snapshot: CapturedScreenshot?) async throws -> CapturedScreenshot {
            reads += 1
            await Task.yield()
            didRead?()
            if let readPixels { return try await readPixels() }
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
        let target = WindowIdentity(id: 20, ownerPID: 41)
        let frozen = FrozenWindow(identity: target, frame: frame, shot: shot)
        let single = DirectCaptureSession.window(target, frame: frame, snapshot: frozen)
        let copy = try await single.capture(includeCursor: { false }) { _, _ in
            Issue.record("frozen single window must not be sampled again")
            return shot
        }
        #expect(copy.shot.image === shot.image && copy.shot.contour == .nativeWindow)
        let second = frame.offsetBy(dx: 20, dy: 0)
        let third = frame.offsetBy(dx: 40, dy: 0)
        let windows = DirectCaptureSession.windows([
            .init(id: 10, frame: second, ownerPID: 11, layer: 0),
            .init(id: 20, frame: frame, ownerPID: 41, layer: 0),
            .init(id: 30, frame: third, ownerPID: 31, layer: 0)
        ], snapshot: frozen)
        var reads: [CGWindowID] = []
        let result = try await windows.capture(includeCursor: { true }) { target, cursor in
            #expect(cursor)
            reads.append(target.id)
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
        let first = MultiWindowSelection.Entry(id: 10, frame: CGRect(x: -45, y: -10, width: 100, height: 60),
                                               ownerPID: 11, layer: 0)
        let second = MultiWindowSelection.Entry(id: 20, frame: CGRect(x: -10, y: 0, width: 100, height: 60),
                                                ownerPID: 41, layer: 0)
        for order in [[first, second], [second, first]] {
            let frozen = FrozenWindow(identity: first.identity, frame: first.frame, shot: red)
            let session = DirectCaptureSession.windows(order, snapshot: frozen)
            let result = try await session.capture(includeCursor: { false }) { target, _ in
                #expect(target == second.identity)
                return blue
            }
            #expect(result.frame == first.frame.union(second.frame) && result.shot.scale == 2)
            let bitmap = NSBitmapImageRep(cgImage: result.shot.image)
            #expect(bitmap.pixelsWide == 270 && bitmap.pixelsHigh == 140)
            let overlap = try #require(bitmap.colorAt(x: 120, y: 60)?.usingColorSpace(.sRGB))
            if order.last?.id == second.id {
                #expect(overlap.blueComponent > 0.9 && overlap.redComponent < 0.1)
            } else {
                #expect(overlap.redComponent > 0.9 && overlap.blueComponent < 0.1)
            }
        }
    }

    private var orderedWindows: [MultiWindowSelection.Entry] {
        [
            .init(id: 10, frame: frame.offsetBy(dx: -20, dy: 0), ownerPID: 11, layer: 0),
            .init(id: 20, frame: frame, ownerPID: 41, layer: 0),
            .init(id: 30, frame: frame.offsetBy(dx: 20, dy: 0), ownerPID: 31, layer: 0)
        ]
    }

    @Test(arguments: [false, true])
    func changedOwnerStopsBeforeTheReplacementOrAnyLaterWindow(multi: Bool) async throws {
        let shot = try screenshot()
        let target = orderedWindows[1].identity
        let session = multi
            ? DirectCaptureSession.windows(orderedWindows, snapshot: nil)
            : DirectCaptureSession.window(target, frame: frame, snapshot: nil)
        var owners: [CGWindowID: pid_t] = [10: 11, 20: multi ? 41 : 42, 30: 31]
        var checked: [WindowIdentity] = []
        var reads: [CGWindowID] = []
        do {
            _ = try await session.capture(includeCursor: { false }) { selected, _ in
                checked.append(selected)
                return try await ScreenCapture.checkedWindowShot(expected: selected.ownerPID, current: owners[selected.id]) {
                    reads.append(selected.id)
                    // Recycle the second ID after capturing the first window.
                    owners[20] = 42
                    return shot
                }
            }
            Issue.record("A replacement window or a partial composite was returned")
        } catch CaptureError.windowOwnerChanged {}
        #expect(checked == (multi ? [orderedWindows[0].identity, target] : [target]))
        #expect(reads == (multi ? [10] : []))
    }

    @Test(arguments: [false, true])
    func cancelledWindowReadCannotPublishLatePixels(multi: Bool) async throws {
        let shot = try screenshot()
        let session = multi
            ? DirectCaptureSession.windows(orderedWindows, snapshot: nil)
            : DirectCaptureSession.window(orderedWindows[0].identity, frame: frame, snapshot: nil)
        var reads: [CGWindowID] = []
        let result = await Task {
            try await session.capture(includeCursor: { false }) { target, _ in
                reads.append(target.id)
                withUnsafeCurrentTask { $0?.cancel() }
                return shot
            }
        }.result
        do {
            _ = try result.get()
            Issue.record("Cancelled capture delivered a screenshot")
        } catch is CancellationError {}
        #expect(reads == [10])
    }

    @Test func frozenPixelsCannotCrossOwnersEvenWithIdenticalFrames() async throws {
        let entry = orderedWindows[1]
        let frozen = FrozenWindow(identity: WindowIdentity(id: 20, ownerPID: 40), frame: frame, shot: try screenshot())
        let live = try screenshot()
        var reads: [WindowIdentity] = []
        for session in [DirectCaptureSession.window(entry.identity, frame: frame, snapshot: frozen),
                        DirectCaptureSession.windows([entry], snapshot: frozen)] {
            _ = try await session.capture(includeCursor: { false }) { target, _ in
                reads.append(target)
                return live
            }
        }
        let region = try await CaptureOverlayController.regionWindowShot(
            entry.identity, matching: frame, frozenWindow: frozen
        ) { target in
            reads.append(target)
            return live
        }
        #expect(region?.image === live.image)
        #expect(reads == Array(repeating: entry.identity, count: 3))
    }

    @Test(arguments: [false, true])
    func ownerConflictStopsRegionDeliveryAndCopyKeeping(cached: Bool) async throws {
        let surface = Surface()
        let session = RegionCaptureSession(surface: surface, isCurrent: { surface.active })
        let shot = try screenshot()
        let preview = cached ? shot : nil
        let target = orderedWindows[1].identity
        var checked = 0
        func read() async throws -> CapturedScreenshot {
            try await CaptureOverlayController.regionPixels(
                target, matching: frame, frozenWindow: nil, snapshot: preview, capture: { window in
                    checked += 1
                    return try await ScreenCapture.checkedWindowShot(expected: window.ownerPID, current: 42) {
                        Issue.record("The replacement must not be read")
                        return shot
                    }
                }
            ) {
                Issue.record("An owner conflict must not read the display")
                return shot
            }
        }
        surface.readPixels = read
        var errors = 0
        func report(_ error: Error) {
            guard case CaptureError.windowOwnerChanged = error else { Issue.record("Unexpected error"); return }
            errors += 1
        }
        let outcome = await session.confirm(frame, annotations: [], snapshot: preview) { _ in
            Issue.record("The editor must not deliver another owner's pixels")
        } onError: { report($0) }
        #expect(outcome == .resumed && surface.restores == 1 && surface.closes == 0)

        let suite = "UnseenTests.window-owner.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = CaptureDeliveryService(settings: AppSettings(defaults: defaults), copy: { _ in
            Issue.record("Copy-and-keep published a replacement window")
        })
        let request = EditorCopySession.Request(isCurrent: { surface.active }, render: read)
        await EditorCopySession().start(request, using: service, onCopy: {
            Issue.record("Copy-and-keep reported success")
        }, onError: report).value
        #expect(request.isCurrent() && errors == 2 && checked == 2)
    }

    @Test(arguments: [false, true])
    func regionFallbackAllowsOrdinaryFailureButNotCancellation(cached: Bool) async throws {
        let shot = try screenshot()
        let preview = cached ? shot : nil
        var areaReads = 0
        func recover(_ capture: (WindowIdentity) async throws -> CapturedScreenshot) async throws -> CapturedScreenshot {
            try await CaptureOverlayController.regionPixels(
                orderedWindows[1].identity, matching: frame, frozenWindow: nil, snapshot: preview, capture: capture
            ) {
                areaReads += 1
                return shot
            }
        }
        do {
            _ = try await recover { _ in throw CancellationError() }
            Issue.record("Interrupted window reads cannot fall back to the display")
        } catch is CancellationError {}
        #expect(areaReads == 0)
        let missing = try await recover { _ in throw CaptureError.windowNotFound }
        let resized = try await recover { _ in CapturedScreenshot(image: shot.image, scale: 1) }
        #expect(missing.image === shot.image && resized.scale == shot.scale)
        #expect(areaReads == (cached ? 0 : 2))
    }
}
