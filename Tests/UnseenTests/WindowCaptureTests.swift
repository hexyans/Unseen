import AppKit
import ScreenCaptureKit
import Testing
@testable import Unseen

@MainActor
struct WindowCaptureTests {
    private func probeCandidate(_ id: Int, pid: pid_t = 5, x: CGFloat = -300) -> WindowCandidate {
        WindowCandidate(windowNumber: id, bounds: CGRect(x: x, y: 40, width: 140, height: 90),
                        layer: 2, ownerPID: pid, ownerName: "Fixture", isOwnedBySelf: false)
    }

    @Test func windowOwnerIsCheckedAgainAtCapture() {
        // The shareable window list for instant capture is newer than the
        // one used by the picker. A different known owner invalidates the ID.
        #expect(ScreenCapture.ownerChanged(from: 41, to: 42))
        #expect(!ScreenCapture.ownerChanged(from: 41, to: 41))
        #expect(!ScreenCapture.ownerChanged(from: 41, to: nil))
        #expect(!ScreenCapture.ownerChanged(from: 0, to: 42))
        #expect(!ScreenCapture.ownerChanged(from: nil, to: 42))
    }

    @Test func foregroundAndConfirmedWindowReadsAllowUnknownOwners() async throws {
        let owners: [(pid_t?, pid_t?)] = [(41, 41), (41, nil), (0, 42), (nil, 42)]
        for (expected, current) in owners {
            var reads = 0
            do {
                _ = try await ScreenCapture.checkedWindowShot(expected: expected, current: current) {
                    reads += 1
                    throw CaptureError.windowNotFound
                }
                Issue.record("Missing bitmap should fail the read")
            } catch CaptureError.windowNotFound {}
            #expect(reads == 1)
        }
    }

    @Test func probeDistinguishesAReusedIDFromAnUnavailableImage() async {
        let item = probeCandidate(9011)
        let size = item.bounds.size
        func probe(ownerPID: pid_t?, size: CGSize) async -> WindowContentProbe {
            await ScreenCapture.WindowProbe().probe(item) {
                [9011: .init(ownerPID: ownerPID, size: size) {
                    Issue.record("Changed windows must not be captured")
                    return nil
                }]
            }
        }
        #expect(await probe(ownerPID: 6, size: size) == .identityChanged)
        #expect(await probe(ownerPID: 6, size: .zero) == .identityChanged)
        #expect(await probe(ownerPID: 5, size: CGSize(width: 142, height: 90)) == .sizeChanged)
        #expect(await probe(ownerPID: 5, size: CGSize(width: 140, height: 82)) == .sizeChanged)
        var measured = false
        let unknown = await ScreenCapture.WindowProbe().probe(item) {
            [9011: .init(ownerPID: nil, size: size) { measured = true; return nil }]
        }
        #expect(unknown == .unavailable)
        #expect(measured)
    }

    @Test(arguments: [1, 2])
    func probePreservesEmptyAndScreenLocalContent(scale: Int) async throws {
        let item = probeCandidate(9012)
        let c = try #require(CGContext(data: nil, width: 140 * scale, height: 90 * scale, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue))
        let blank = try #require(c.makeImage())
        #expect(await ScreenCapture.probeResult(for: item, image: nil) == .unavailable)
        #expect(await ScreenCapture.probeResult(for: item, image: blank) == .empty)
        c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        c.setFillColor(CGColor(gray: 0.5, alpha: 1))
        c.fill(CGRect(x: 40, y: 12, width: 60, height: 28))
        let image = try #require(c.makeImage())
        let probe = await ScreenCapture.probeResult(for: item, image: image)
        guard case .content(let rect) = probe else { Issue.record("Opaque content missing"); return }
        #expect(item.bounds.contains(rect))
        #expect(rect.contains(CGPoint(x: -230, y: 64)))
        #expect(!rect.contains(CGPoint(x: -230, y: 108)))
        #expect(!rect.contains(CGPoint(x: -290, y: 64)))
    }

    @Test(arguments: [CGSize(width: 142, height: 90), CGSize(width: 140, height: 88)])
    func staleWindowSizeCannotSelectTheOldBoundsOrAWindowBehindThem(size: CGSize) async {
        let front = probeCandidate(9014)
        let back = probeCandidate(9015)
        let search = WindowPicker.Search(at: CGPoint(x: -230, y: 85), candidates: [front, back], ownPID: 7)
        let probe = ScreenCapture.WindowProbe()
        let outcome = await search.resolve { candidate in
            await probe.probe(candidate) {
                [9014: .init(ownerPID: 5, size: size) {
                    Issue.record("The frame changed during enumeration")
                    return nil
                }]
            }
        }
        #expect(outcome?.pick == nil)
        #expect(outcome?.changedWindowNumber == front.windowNumber)
        #expect(outcome?.rows.map(\.reject) == [.sizeChanged])
    }

    @Test(arguments: [1, 2], [99, 100, 101])
    func probeMapsEachAxisIndependently(scale: Int, width: Int) async throws {
        // SCK may round the width differently by one point. On a tall
        // window this must not move the bottom strip past the pointer.
        let frame = CGRect(x: -300, y: 40, width: 100, height: 800)
        let candidate = WindowCandidate(windowNumber: 9013, bounds: frame, layer: 1,
                                        ownerPID: 5, ownerName: "Fixture", isOwnedBySelf: false)
        let c = try #require(CGContext(data: nil, width: width * scale, height: 800 * scale,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(gray: 0.5, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: width * scale, height: 40 * scale))
        let image = try #require(c.makeImage())
        let result = await ScreenCapture.WindowProbe().probe(candidate) {
            [9013: .init(ownerPID: 5, size: CGSize(width: width, height: 800)) { image }]
        }
        guard case .content(let rect) = result else { Issue.record("Bottom strip missing"); return }
        #expect(rect.contains(CGPoint(x: -250, y: 44)))
        #expect(rect.contains(CGPoint(x: -250, y: 78)))
        #expect(!rect.contains(CGPoint(x: -250, y: 86)))
        #expect(frame.contains(rect))
    }

    @Test func onlyOneWindowListIsReadPerSearchAndEveryClickRechecksTheOwner() async throws {
        let a = probeCandidate(9021)
        let b = probeCandidate(9022)
        let context = try #require(CGContext(data: nil, width: 140, height: 90, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let blank = try #require(context.makeImage())
        var reads = 0, captures = 0
        func load() async -> [CGWindowID: ScreenCapture.WindowProbe.Window] {
            reads += 1
            return [
                9021: .init(ownerPID: reads == 1 ? 5 : 6, size: a.bounds.size) { captures += 1; return blank },
                9022: .init(ownerPID: 5, size: b.bounds.size) { captures += 1; return nil }
            ]
        }
        let search = WindowPicker.Search(at: CGPoint(x: -200, y: 70), candidates: [a, b], ownPID: 7)
        let first = ScreenCapture.WindowProbe()
        let original = await search.resolve { await first.probe($0, load: load) }
        #expect(original?.rows.map(\.reject) == [.emptyContent, nil])
        #expect(original?.pick?.candidate == b)
        #expect(reads == 1)
        #expect(captures == 2)
        let second = ScreenCapture.WindowProbe()
        let changed = await search.resolve { await second.probe($0, load: load) }
        #expect(changed?.rows.map(\.reject) == [.identityChanged])
        #expect(changed?.pick == nil)
        #expect(reads == 2)
        #expect(captures == 2)
    }

    @Test(arguments: [false, true])
    func lateOrCancelledEnumerationCannotAffectTheNextClick(cancel: Bool) async {
        let candidate = probeCandidate(9031)
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (pause, resume) = AsyncStream<Void>.makeStream()
        let early = Task {
            await ScreenCapture.WindowProbe().probe(candidate) {
                signal.finish()
                for await _ in pause {}
                return [9031: .init(ownerPID: 6, size: candidate.bounds.size) {
                    Issue.record("A cancelled or replaced window must not be captured")
                    return nil
                }]
            }
        }
        for await _ in started {}
        if cancel { early.cancel() }
        let current = ScreenCapture.WindowProbe()
        var reads = 0
        func load() async -> [CGWindowID: ScreenCapture.WindowProbe.Window] {
            reads += 1
            return [9031: .init(ownerPID: 5, size: candidate.bounds.size) { nil }]
        }
        #expect(await current.probe(candidate, load: load) == .unavailable)
        resume.finish()
        #expect(await early.value == (cancel ? .unavailable : .identityChanged))
        #expect(await current.probe(candidate, load: load) == .unavailable)
        #expect(reads == 1)
    }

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
        let target = WindowIdentity(id: 11, ownerPID: 41)
        let frozen = FrozenWindow(identity: target, frame: frame, shot: shot)
        #expect(frozen.image(for: target, in: frame.offsetBy(dx: 0.5, dy: 0))?.image === image)
        #expect(frozen.image(for: target, in: frame.offsetBy(dx: 1, dy: 0)) == nil)
        #expect(frozen.image(for: WindowIdentity(id: 12, ownerPID: 41), in: frame) == nil)
        #expect(frozen.image(for: WindowIdentity(id: 11, ownerPID: 42), in: frame) == nil)
        #expect(frozen.image(for: WindowIdentity(id: 11, ownerPID: 0), in: frame)?.image === image)
    }
}
