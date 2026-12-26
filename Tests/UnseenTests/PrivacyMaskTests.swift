import AppKit
import Testing
@testable import Unseen

struct PrivacyMaskTests {
    @Test func sensitiveLines() {
        for line in ["电话 138 1234 5678", "me@example.org", "IP 192.168.1.10", "Token: abcdef012345",
                     "11010119900101001X", "4111 1111 1111 1111", "微信号：sample_123"] {
            #expect(PrivacyScan.sensitive(line))
        }
        for line in ["明天上午见", "2026-12-25", "token count 120"] {
            #expect(!PrivacyScan.sensitive(line))
        }
    }

    @Test func syntheticChat() throws {
        let c = try #require(CGContext(data: nil, width: 500, height: 400, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(gray: 0.95, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 500, height: 400))
        c.setFillColor(red: 0.1, green: 0.3, blue: 0.7, alpha: 1)
        for (x, y) in [(16, 70), (444, 180), (16, 250), (230, 340)] {
            c.fill(CGRect(x: x, y: 400 - y - 40, width: 40, height: 40))
        }
        let image = try #require(c.makeImage())
        let name = CGRect(x: 68, y: 71, width: 56, height: 13)
        let message = CGRect(x: 78, y: 103, width: 140, height: 16)
        let reply = CGRect(x: 372, y: 192, width: 50, height: 16)
        let title = CGRect(x: 210, y: 18, width: 80, height: 16)
        let masks = PrivacyScan.chatRegions(image, lines: [name, message, reply, title])
        for p in [CGPoint(x: 36, y: 90), CGPoint(x: 464, y: 200), CGPoint(x: 36, y: 270),
                  CGPoint(x: 90, y: 75), CGPoint(x: 240, y: 26)] {
            #expect(masks.contains { $0.contains(p) })
        }
        for p in [CGPoint(x: 100, y: 110), CGPoint(x: 393, y: 200), CGPoint(x: 250, y: 360)] {
            #expect(!masks.contains { $0.contains(p) })
        }
    }
}

extension PrivacyMaskTests {
    @MainActor @Test func reviewAndExport() throws {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let overlay = CaptureOverlayView(frame: frame, mode: .region, prefilledSelection: frame.insetBy(dx: 50, dy: 50),
                                         showCrosshair: false, rendersOffscreen: true)
        #expect(overlay.performMoreMenuForTesting(title: "微信打码（含头像、昵称）…"))
        let review = try #require(overlay.subviews.compactMap { $0 as? PrivacyReviewView }.first)
        review.apply()
        #expect(overlay.annotationsForTesting.isEmpty)
        let box = CGRect(x: 0.25, y: 0.125, width: 0.5, height: 0.25)
        let other = CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.1)
        review.show([box, other])
        review.toggle(at: CGPoint(x: 0.2, y: 0.85))
        review.apply()
        #expect(overlay.annotationsForTesting == [.privacyMask([box])])
        #expect(overlay.undoForTesting())
        #expect(overlay.annotationsForTesting.isEmpty)
        #expect(overlay.redoForTesting())
        let manual = Annotation(tool: .mosaic, points: [.zero, CGPoint(x: 1, y: 1)], color: .black, lineWidth: 1)
        func pixels(_ gray: CGFloat) throws -> Data {
            let c = try #require(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.setFillColor(gray: gray, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
            let base = try #require(c.makeImage())
            let rendered = try #require(AnnotationRenderer.flattened(base: base,
                annotations: overlay.annotationsForTesting + [manual], referencePointSize: CGSize(width: 64, height: 64)))
            return try #require(rendered.dataProvider?.data) as Data
        }
        let white = try pixels(1), black = try pixels(0)
        for y in 16..<48 {
            let offset = (y * 128 + 32) * 4
            #expect(white[offset..<offset+256] == black[offset..<offset+256])
        }
        #expect(white[110 * 512 + 100] != black[110 * 512 + 100])
        #expect(overlay.performMoreMenuForTesting(title: "智能隐私打码…"))
        overlay.cancelOperation(nil)
        #expect(overlay.annotationsForTesting == [.privacyMask([box])])
    }
}
