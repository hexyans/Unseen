import CoreText
import Foundation
import Testing
@testable import Unseen

struct PrivacyScanTests {
    private func context() throws -> CGContext {
        let context = try #require(CGContext(data: nil, width: 600, height: 80, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 80))
        return context
    }

    @Test func missingOrWholeWordGeometryKeepsTheMessage() throws {
        let text = "📬 发到alex@example.org或打13812345678就好"
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 20, nil)
        ]))
        let frame = CGRect(x: 12, y: 22, width: CTLineGetTypographicBounds(line, nil, nil, nil), height: 20)
        let image = try #require(try context().makeImage())
        for estimate in [nil, frame, frame.insetBy(dx: 0, dy: 3), CGRect.null] {
            let boxes = SensitiveTextBounds.boxes(in: text, line: frame, image: image) { _ in estimate }
            try #require(boxes.count == 2)
            for (box, token) in zip(boxes, ["alex@example.org", "13812345678"]) {
                let span = try #require(text.range(of: token))
                let left = frame.minX + CTLineGetOffsetForStringIndex(line, span.lowerBound.utf16Offset(in: text), nil)
                let right = frame.minX + CTLineGetOffsetForStringIndex(line, span.upperBound.utf16Offset(in: text), nil)
                #expect(abs(box.minX - left) <= 4)
                #expect(abs(box.maxX - right) <= 4)
            }
        }
    }

    @Test func droppedNeighborMustNotShiftTheFieldIntoPunctuation() throws {
        let text = "我的号码（010）1234-5678，好"
        let image = try #require(try context().makeImage())
        let line = CGRect(x: 46, y: 20, width: 318, height: 22)
        let field = CGRect(x: 135, y: 20, width: 163, height: 22)
        let result = try #require(SensitiveTextBounds.boxes(in: text, line: line, image: image) { _ in field }.first)
        #expect(abs(result.maxX - field.maxX) <= 2)
    }

    @Test func joinsOnlyAlignedFragmentsOfTheSameField() throws {
        func fragment(_ text: String, _ x: CGFloat, _ w: CGFloat, y: CGFloat = 20) -> SensitiveTextBounds.Fragment {
            .init(text: text, frame: CGRect(x: x, y: y, width: w, height: 20)) { _ in nil }
        }
        let image = try #require(try context().makeImage())
        let phone = [fragment("📱 手机 138", 0, 100), fragment("1234", 106, 44), fragment("•5678 或", 149, 80)]
        let email = [fragment("demo@", 237, 70), fragment("example.org 谢谢", 312, 164)]
        let boxes = SensitiveTextBounds.boxes(in: (phone + email).reversed(), image: image)
        try #require(boxes.count == 2)
        #expect(boxes[0].contains(CGPoint(x: 85, y: 25)))
        #expect(boxes[0].contains(CGPoint(x: 193, y: 25)))
        #expect(boxes[1].contains(CGPoint(x: 255, y: 25)))
        #expect(boxes[1].contains(CGPoint(x: 410, y: 25)))
        for x in [25, 220, 460] {
            #expect(!boxes.contains { $0.contains(CGPoint(x: x, y: 25)) })
        }
        for other in [fragment("12345678", 280, 88), fragment("12345678", 106, 88, y: 47)] {
            #expect(SensitiveTextBounds.boxes(in: [phone[0], other], image: image).isEmpty)
        }
    }

    @Test func secondReadingOnlyRepairsSuspectFieldsOnTheSameRow() {
        let face = CGRect(x: 280, y: 15, width: 38, height: 38)
        let wide = CGRect(x: 84, y: 15, width: 230, height: 38)
        let line = CGRect(x: 84, y: 23, width: 169, height: 22)
        func sample(_ text: String, _ frame: CGRect) -> SensitiveTextBounds.Fragment {
            .init(text: text, frame: frame) { _ in nil }
        }
        let original = sample("电话：010-123456780•", wide)
        let garbled = sample("829SD8Z188L", line)
        let clear = sample("电话：010-12345678", line)
        let unrelated = sample("13912345678", line.offsetBy(dx: 0, dy: 34))
        #expect(original.needsRetry(identities: [face]))
        #expect(garbled.needsRetry(identities: []))
        #expect(!clear.needsRetry(identities: [face]))
        #expect(!sample("明天下午见", line).needsRetry(identities: [face]))
        #expect(!sample("10:25", line).needsRetry(identities: []))
        #expect(!sample("ok", wide).needsRetry(identities: [face]))
        #expect(original.replacement(in: [unrelated, clear])?.text == clear.text)
        #expect(original.replacement(in: [unrelated, sample("明天见", line)]) == nil)
    }

    @Test func wordBoxIncludingSpacesLeavesRoomAroundConjunction() throws {
        let c = try context()
        c.setFillColor(gray: 0, alpha: 1)
        c.fill(CGRect(x: 100, y: 30, width: 132, height: 20))
        c.fill(CGRect(x: 242, y: 30, width: 20, height: 20))
        c.fill(CGRect(x: 272, y: 30, width: 132, height: 20))
        let image = try #require(c.makeImage())
        let text = "电话 13812345678 或 13912345678 均可"
        let line = CGRect(x: 48, y: 26, width: 408, height: 28)
        let boxes = SensitiveTextBounds.boxes(in: text, line: line, image: image) { range in
            CGRect(x: text[range] == "13812345678" ? 95 : 267, y: 26, width: 142, height: 28)
        }
        try #require(boxes.count == 2)
        #expect((232...236).contains(boxes[0].maxX))
        #expect((268...272).contains(boxes[1].minX))
    }

    @Test @MainActor func tightFieldMasksPreserveNeighborPixelsOnExport() throws {
        let c = try context()
        // A phone and an email on one line, with ink from adjoining words two pixels away.
        let first = CGRect(x: 84, y: 30, width: 132, height: 20)
        let second = CGRect(x: 258, y: 30, width: 190, height: 20)
        let words = [CGRect(x: 44, y: 30, width: 38, height: 20), CGRect(x: 218, y: 30, width: 38, height: 20),
                     CGRect(x: 450, y: 30, width: 38, height: 20)]
        c.setFillColor(gray: 0, alpha: 1)
        for box in words + [first, second] {
            c.fill(box.insetBy(dx: 0, dy: 2))
            c.clear(box.insetBy(dx: 3, dy: 5))
        }
        let base = try #require(c.makeImage())
        let text = "电话13812345678邮箱alex@example.org收到"
        let line = CGRect(x: 44, y: 30, width: 444, height: 20)
        let boxes = SensitiveTextBounds.boxes(in: text, line: line, image: base) { range in
            switch text[range] {
            case "13812345678": first.insetBy(dx: 3, dy: 0)
            case "alex@example.org": second.insetBy(dx: -3, dy: 0)
            default: nil
            }
        }
        try #require(boxes.count == 2)
        #expect(boxes[0].contains(first))
        #expect(boxes[1].contains(second))
        let size = CGSize(width: base.width, height: base.height)
        let masks = boxes.map { $0.applying(CGAffineTransform(scaleX: 1 / size.width, y: 1 / size.height)) }
        func render(_ annotations: [Annotation]) throws -> CGImage {
            try #require(AnnotationRenderer.flattened(base: base, annotations: annotations, referencePointSize: size))
        }
        let plain = try render([])
        let masked = try render([.privacyMask(masks, blockSize: 7)])
        func pixels(_ image: CGImage, _ box: CGRect) throws -> Data {
            let part = try #require(image.cropping(to: box))
            let context = try #require(CGContext(data: nil, width: part.width, height: part.height, bitsPerComponent: 8,
                bytesPerRow: 4 * part.width, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(part, in: CGRect(origin: .zero, size: box.size))
            return Data(bytes: try #require(context.data), count: context.bytesPerRow * part.height)
        }
        for box in words { #expect(try pixels(plain, box) == pixels(masked, box)) }
        for box in [first, second] { #expect(try pixels(plain, box) != pixels(masked, box)) }
    }
}
