import CoreText
import Foundation
import Testing
@testable import Unseen

// These fixtures all request Core Text fonts. Running them together
// can leave every worker waiting for the system font service.
@Suite(.serialized)
struct PrivacyScanTests {
    private func context() throws -> CGContext {
        let context = try #require(CGContext(data: nil, width: 600, height: 80, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 80))
        return context
    }

    @Test(arguments: [false, true])
    func detectsSeparateFieldsInRenderedMessage(dark: Bool) throws {
        let text = "Call 13812345678 or alex@example.org today"
        let c = try context()
        c.setFillColor(gray: dark ? 0.12 : 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 24, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: dark ? 1 : 0, alpha: 1)
        ]))
        c.textPosition = CGPoint(x: 20, y: 30)
        CTLineDraw(line, c)
        let image = try #require(c.makeImage())
        func x(_ index: String.Index) -> CGFloat {
            (20 + CTLineGetOffsetForStringIndex(line, index.utf16Offset(in: text), nil)) / CGFloat(c.width)
        }
        func verify(_ boxes: [CGRect]) throws {
            #expect(boxes.count == 2)
            for token in ["13812345678", "alex@example.org", "Call", "or", "today"] {
                let indices = try #require(text.range(of: token))
                let left = x(indices.lowerBound), right = x(indices.upperBound)
                let sensitive = token == "13812345678" || token == "alex@example.org"
                for fraction: CGFloat in [0.1, 0.5, 0.9] {
                    let point = CGPoint(x: left + (right - left) * fraction, y: 0.5)
                    #expect(boxes.contains { $0.contains(point) } == sensitive, "Unexpected mask for \(token)")
                }
            }
        }
        // Reproduce a full-line OCR box on every host. Exercise the actual
        // rendered pixels and the same normalization and merging as detect().
        let frame = CGRect(x: 20, y: 28, width: CTLineGetTypographicBounds(line, nil, nil, nil), height: 24)
        let row = SensitiveTextBounds.Fragment(text: text, frame: frame) { _ in frame }
        try verify(PrivacyScan.regions(in: image, fragments: [row], times: [], facesAndCodes: []) {
            Issue.record("A clean message should not need another OCR pass")
            return []
        })
        // Some headless runners return unknownError from the native requests.
        // UNSEEN_TEST_VISION=1 adds the same assertions against live recognition.
        if ProcessInfo.processInfo.environment["UNSEEN_TEST_VISION"] == "1" {
            try verify(PrivacyScan.detect(image))
        }
    }

    // Each page has four messages. Odd spans between separators need masking.
    // Count a field as covered only when every non-space character center is covered.
    @Test(arguments: [false, true], [16.0, 24.0])
    func messagePages(dark: Bool, size: Double) throws {
        let pages = [
            ["[|123456|] is your OTP.", "[|563872|] is your OTP.", "[|734562|] is your OTP.", "[|985678|] is your OTP."],
            ["|alice@example.org|&|bob@example.net|", "[|QWER|] is your OTP: VALID FOR 5 MINUTES",
             "[|QWER|] is your OTP: 2026-12-25", "HERE IS YOUR OTP: |123456|"],
            ["OTP: VALID UNTIL 10:20. Your OTP: |VALID|.", "验证码： ［|QWER|］，请勿泄漏",
             "验证码： [|123456|]，请勿泄漏", "请在 10:20 前使用"],
            ["OTP: [|SPECTRUM|].", "Your OTP: [|QWERZXCV|].",
             "Your OTP: [|BROADWAY|].", "Your OTP: [|ZXCVZXCV|]."],
            ["请联系|13812345678|再确认", "发到 |alex@example.org| 就好", "我先去开会了", "今天 10:20"],
            ["请发到 |team.o'neil@example.org| 谢谢", "发到 |sample&demo@example.org| 就好",
             "【|ABCD|】是你的短信验证码", "验证码：【|QWER|】 10:20"],
            ["|563872| 是你的验证码", "验证码：|124 568|，别转发", "订单号：13812345678", "12:34 收到"],
            ["Call |139 1234 5678| or |demo@example.org| today", "QQ号：|123456789|，加我", "周末一起吃饭", "2026-12-25"],
            ["Your verification code is |348-562|", "|654321| is your verification code.", "123456", "下次再聊"],
            ["手机：|13800138000|，邮箱 |test@example.com|", "微信号：|sample_123|，谢谢", "明天下午见", "还有别的联系方式吗？"],
            ["联系电话 |010-12345678| 或 |400-123-4567|", "加我 |@sample_demo| 就行", "Order ID: 4111111111111111", "今天 12:30"]
        ]
        for page in pages {
            let c = try #require(CGContext(data: nil, width: 720, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.setFillColor(gray: dark ? 0.12 : 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
            var probes: [(String, Bool, [CGPoint])] = []
            var rows: [SensitiveTextBounds.Fragment] = []
            for (index, message) in page.enumerated() {
                let parts = message.components(separatedBy: "|")
                let text = parts.joined()
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, size, nil),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: dark ? 1 : 0, alpha: 1)
                ]))
                let baseline = CGFloat(48 + index * 50)
                c.textPosition = CGPoint(x: 25, y: CGFloat(c.height) - baseline)
                CTLineDraw(line, c)
                let frame = CGRect(x: 25, y: baseline - size * 0.8,
                                   width: CTLineGetTypographicBounds(line, nil, nil, nil), height: size)
                rows.append(.init(text: text, frame: frame) { _ in nil })
                func x(_ offset: Int) -> CGFloat { 25 + CTLineGetOffsetForStringIndex(line, offset, nil) }
                var offset = 0
                for (partIndex, part) in parts.enumerated() where !part.isEmpty {
                    var points: [CGPoint] = []
                    for character in part {
                        let start = x(offset)
                        offset += character.utf16.count
                        guard !character.isWhitespace else { continue }
                        points.append(CGPoint(x: (start + x(offset)) / 2 / CGFloat(c.width),
                                              y: (baseline - size * 0.33) / CGFloat(c.height)))
                    }
                    probes.append((part, !partIndex.isMultiple(of: 2), points))
                }
            }
            let image = try #require(c.makeImage())
            func verify(_ boxes: [CGRect]) {
                for (part, sensitive, points) in probes {
                    let covered = points.filter { p in boxes.contains { $0.contains(p) } }.count
                    #expect(covered == (sensitive ? points.count : 0), "Unexpected coverage for \(part)")
                }
            }
            verify(try PrivacyScan.regions(in: image, fragments: rows, times: [], facesAndCodes: [], reread: { [] }))
            if ProcessInfo.processInfo.environment["UNSEEN_TEST_VISION"] == "1" {
                verify(try PrivacyScan.detect(image))
            }
        }
    }

    @Test(arguments: [false, true], [16.0, 24.0])
    func bracketsDoNotClipTheFirstOrLastGlyph(dark: Bool, size: Double) throws {
        func verify(_ code: String, font: String, before: String = "[", after: String = "] is your OTP.",
                    recognized: String? = nil, opacity: (left: CGFloat, right: CGFloat) = (1, 1),
                    bracketScale: CGFloat = 1) throws {
            let c = try context()
            c.setFillColor(gray: dark ? 0.12 : 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
            let text = before + code + after
            let message = NSMutableAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: dark ? 1 : 0, alpha: 1)
            ])
            let first = before.utf16.count, last = first + code.utf16.count
            for (index, alpha) in [(first - 1, opacity.left), (last, opacity.right)] {
                let range = NSRange(location: index, length: 1)
                if bracketScale != 1 {
                    let mark = CTFontCreateWithName(font as CFString, size * bracketScale, nil)
                    message.addAttribute(NSAttributedString.Key(kCTFontAttributeName as String), value: mark, range: range)
                }
                if alpha < 1 {
                    let color = CGColor(gray: dark ? 1 : 0, alpha: alpha)
                    message.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String),
                                         value: color, range: range)
                }
            }
            let line = CTLineCreateWithAttributedString(message)
            c.textPosition = CGPoint(x: 25, y: 22)
            CTLineDraw(line, c)
            let image = try #require(c.makeImage())
            let frame = CGRect(x: 25, y: 58 - size * 0.8,
                               width: CTLineGetTypographicBounds(line, nil, nil, nil), height: size)
            func x(_ index: Int) -> CGFloat { 25 + CTLineGetOffsetForStringIndex(line, index, nil) }
            let open = x(first - 1), start = x(first), end = x(last), close = x(last + 1)
            let value = CGRect(x: start, y: frame.minY, width: end - start, height: size)
            let wrapped = CGRect(x: open, y: frame.minY, width: close - open, height: size)
            let unrelated = CGRect(x: frame.maxX - size * 2, y: frame.minY, width: size * 2, height: size)
            for word in [nil, frame, value, value.insetBy(dx: 2, dy: 0), wrapped, unrelated] {
                let boxes = SensitiveTextBounds.boxes(in: recognized ?? text, line: frame, image: image) { _ in word }
                try #require(boxes.count == 1)
                // Never shrink past a whole pixel in the field. A spurious
                // bracket in OCR has no visible tip to trim against.
                let box = boxes[0]
                #expect(box.minX <= ceil(start) && box.maxX >= floor(end), "\(font) \(code) \(box)")
                if bracketScale == 1 && opacity.left > 0 && opacity.right > 0 {
                    #expect(box.minX > (open + start) / 2 && box.maxX <= (end + close) / 2, "\(font) \(code) \(box)")
                } else if opacity == (0, 0) && word == wrapped {
                    #expect(box.minX >= floor(open) && box.maxX <= ceil(close), "\(font) \(code) \(box)")
                }
            }
        }
        for code in ["123456", "QWER"] { try verify(code, font: "Helvetica") }
        for code in ["IIII", "WWWW", "QWER"] { try verify(code, font: "Menlo") }
        try verify("SPECTRUM", font: "Helvetica", before: "OTP: [", after: "].", recognized: "OTP: ISPECTRUM].")
        try verify("QWERZXCV", font: "Helvetica", before: "OTP: [", after: "].", recognized: "OTP: [QWERZXCVI.")
        for alpha: CGFloat in [0.2, 0] {
            try verify("0000", font: "Helvetica", opacity: (alpha, alpha))
            try verify("OOOO", font: "Helvetica", before: "OTP: [", after: "]", opacity: (alpha, alpha))
            try verify("0000", font: "Menlo", before: "OTP: [", after: "] is your code.", opacity: (alpha, alpha))
        }
        // One visible bracket offers no evidence about the other edge.
        try verify("0000", font: "Helvetica", opacity: (1, 0))
        try verify("OOOO", font: "Helvetica", before: "OTP: [", after: "]", opacity: (0, 1))
        try verify("OOOQ", font: "Menlo", opacity: (1, 0))
        try verify("0000", font: "Helvetica", bracketScale: 0.75)
        try verify("WWWW", font: "Menlo", before: "验证码： ［", after: "］，请勿泄漏")
        try verify("QWER", font: "PingFangSC-Regular", before: "验证码： ［", after: "］，请勿泄漏")
    }

    @Test func cleanFieldDoesNotSuppressRetryForGarbledNeighbor() throws {
        let image = try #require(try context().makeImage())
        let frame = CGRect(x: 20, y: 28, width: 530, height: 24)
        func row(_ text: String) -> SensitiveTextBounds.Fragment {
            .init(text: text, frame: frame) { _ in nil }
        }
        let clean = row("Call 13912345678 or alex@example.org today")
        let damaged = row("Call 13912S45678 or alex@example.org today")
        #expect(!clean.needsRetry(identities: []))
        #expect(damaged.needsRetry(identities: []))
        #expect(row("13812345678 或 alex®example.org").needsRetry(identities: []))
        #expect(!row("13812345678 明天下午 12:30").needsRetry(identities: []))
        let boxes = try PrivacyScan.regions(in: image, fragments: [damaged], times: [], facesAndCodes: []) { [clean] }
        #expect(boxes.count == 2)
        for x: CGFloat in [150, 390] {
            #expect(boxes.contains { $0.contains(CGPoint(x: x / 600, y: 0.5)) })
        }
    }

    @Test func paddedRegionsCoverFractionalEdgePixels() throws {
        let image = try #require(try context().makeImage())
        let region = CGRect(x: 40.45, y: 20.25, width: 96, height: 15)
        let boxes = try PrivacyScan.regions(in: image, fragments: [], times: [], facesAndCodes: [region]) { [] }
        let mask = try #require(boxes.first).applying(CGAffineTransform(scaleX: 600, y: 80))
        #expect(mask.contains(region.insetBy(dx: -2, dy: -2).integral))
    }

    @Test func retryKeepsOtherFieldsAndClipsNonTextRegionsToImage() throws {
        let image = try #require(try context().makeImage())
        func row(_ text: String, x: Int) -> SensitiveTextBounds.Fragment {
            .init(text: text, frame: CGRect(x: x, y: 28, width: 146, height: 24)) { _ in nil }
        }
        let first = row("13812345678", x: 68)
        let garbled = row("829SD8Z188L", x: 300)
        let portrait = CGRect(x: -4, y: 20, width: 36, height: 36)
        let nested = portrait.insetBy(dx: 10, dy: 10)
        let code = CGRect(x: 555, y: 28, width: 55, height: 55)
        var calls = 0
        let boxes = try PrivacyScan.regions(in: image, fragments: [first, garbled], times: [],
                                           facesAndCodes: [portrait, nested, code]) {
            calls += 1
            return [row("普通消息", x: 68), row("13912345678", x: 300)]
        }
        #expect(calls == 1)
        #expect(boxes.count == 4)
        #expect(boxes.allSatisfy { CGRect(x: 0, y: 0, width: 1, height: 1).contains($0) })
        for x: CGFloat in [1, 100, 415, 599] {
            #expect(boxes.contains { $0.contains(CGPoint(x: x / 600, y: 0.5)) })
        }
        #expect(!boxes.contains { $0.contains(CGPoint(x: 250.0 / 600, y: 0.5)) })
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

    @Test func portraitPaddingCannotConsumeTheStartOfACode() throws {
        let image = try #require(try context().makeImage())
        let line = CGRect(x: 20, y: 20, width: 186, height: 36)
        let field = CGRect(x: 86, y: 20, width: 81, height: 36)
        let boxes = SensitiveTextBounds.boxes(in: "验证码：563872●", line: line, image: image) { _ in field }
        let mask = try #require(boxes.first)
        #expect(mask.contains(field))
        #expect(mask.minX >= field.minX - 4)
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

    @Test func secondReadingOnlyRepairsSuspectFieldsOnTheSameRow() throws {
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
        let image = try #require(try context().makeImage())
        func repaired(_ row: SensitiveTextBounds.Fragment, _ alternatives: [SensitiveTextBounds.Fragment]) -> [CGRect] {
            SensitiveTextBounds.boxes(in: [row], image: image, retrying: [row], with: alternatives)
        }
        #expect(repaired(original, [unrelated, clear]) == SensitiveTextBounds.boxes(in: [clear], image: image))
        #expect(repaired(original, [unrelated, sample("明天见", line)]).isEmpty)
        let partial = sample("13812345678 139123456780•", wide)
        let right = sample("13912345678", CGRect(x: 180, y: 23, width: 115, height: 22))
        #expect(partial.needsRetry(identities: [face]))
        let pair = repaired(partial, [unrelated, right])
        #expect(pair.count == 2)
        #expect(pair.contains { $0.contains(CGPoint(x: 110, y: 33)) })
        #expect(pair.contains { $0.contains(CGPoint(x: 266, y: 33)) })
        let merged = sample("Talegram @sample.dem●", wide)
        let corrected = sample("Telegram @sample_demo", line)
        #expect(repaired(merged, [corrected]) == SensitiveTextBounds.boxes(in: [corrected], image: image))
        // The OCR text can be right while its line box extends into the
        // portrait. The second pass corrects the width without changing font size.
        let padded = sample("打我电话13912345678就好了", CGRect(x: 84, y: 23, width: 211, height: 22))
        let tighter = sample(padded.text, line)
        #expect(repaired(padded, [tighter]) == SensitiveTextBounds.boxes(in: [tighter], image: image))
        for (email, part, x) in [("13812345678@qq.com", "13812345678", 84), ("alex@example.org", "@example", 133)] {
            let full = sample(email, wide)
            let fragment = sample(part, CGRect(x: x, y: 23, width: 140, height: 22))
            #expect(repaired(full, [fragment]) == SensitiveTextBounds.boxes(in: [full], image: image))
            let missedDomain = sample(part, wide)
            #expect(repaired(missedDomain, [full]) == SensitiveTextBounds.boxes(in: [full], image: image))
        }
    }

    @Test(arguments: [1, 2, 6], [0.0, 0.97])
    func highResolutionFieldKeepsAMarginOnlyInBlankColumns(gap: Int, neighborGray: Double) throws {
        let c = try context()
        let ink = CGRect(x: 160, y: 22, width: 264, height: 36)
        let before = ink.offsetBy(dx: -ink.width - CGFloat(gap), dy: 0)
        let after = ink.offsetBy(dx: ink.width + CGFloat(gap), dy: 0)
        c.setFillColor(gray: 0, alpha: 1)
        c.fill(ink)
        // Even an antialiased neighbor below the normal ink threshold stops expansion.
        c.setFillColor(gray: neighborGray, alpha: 1)
        c.fill([before, after])
        let image = try #require(c.makeImage())
        let line = CGRect(x: 54, y: 17, width: 480, height: 46)
        // Vision's word box can start inside a narrow first digit. The closest
        // blank column then leaves only one pixel between the edge and the ink.
        let boxes = SensitiveTextBounds.boxes(in: "电话13912345678收到", line: line, image: image) { _ in
            ink.insetBy(dx: 2, dy: 0)
        }
        let mask = try #require(boxes.first)
        let margin = CGFloat(min(gap, 3))
        #expect(mask.minX == ink.minX - margin)
        #expect(mask.maxX == ink.maxX + margin)
        #expect(!mask.intersects(before) && !mask.intersects(after))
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

    @Test(arguments: [false, true]) @MainActor
    func tightFieldMasksPreserveNeighborPixelsOnExport(includesAdjacentCharacter: Bool) throws {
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
            case "13812345678": includesAdjacentCharacter
                ? first.union(CGRect(x: 64, y: 30, width: 20, height: 20)) : first.insetBy(dx: 3, dy: 0)
            case "alex@example.org": includesAdjacentCharacter
                ? second.union(CGRect(x: 448, y: 30, width: 20, height: 20)) : second.insetBy(dx: -3, dy: 0)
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
