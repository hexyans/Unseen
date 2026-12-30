import AppKit
import Testing
@testable import Unseen

struct ChatAvatarTests {
    @Test(arguments: [true, false], [1, 2])
    func wideSingleLineReply(incoming: Bool, scale: Int) throws {
        let width = 832, height = 64
        let f = CGFloat(scale)
        let pixels = CGAffineTransform(scaleX: f, y: f)
        func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> CGRect {
            CGRect(x: incoming ? x : width - x - w, y: y, width: w, height: h)
        }
        let avatar = box(16, 10, 44, 44)
        let words = [box(79, 24, 16, 16), box(101, 24, 68, 16),
                     box(364, 24, 86, 16), box(677, 24, 110, 16)]
        func scan(_ length: Int, ink: [CGRect], avatarVisible: Bool = true,
                  nested: [CGRect] = [], clock: CGRect? = nil, window: CGRect? = nil, expected: CGRect? = nil) throws {
            let c = try #require(CGContext(data: nil, width: width * scale, height: height * scale,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.translateBy(x: 0, y: CGFloat(height * scale))
            c.scaleBy(x: f, y: -f)
            c.setFillColor(gray: 0.14, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: width, height: height))
            if let window {
                c.setFillColor(gray: 0.33, alpha: 1)
                c.fill(window)
            }
            c.setFillColor(gray: 0.8, alpha: 1)
            if avatarVisible { c.fill(avatar) }
            c.setFillColor(gray: 0.58, alpha: 1)
            c.fill(box(65, 10, length, 44))
            if !nested.isEmpty {
                c.setFillColor(gray: 0.4, alpha: 1)
                c.fill(nested)
            }
            c.setFillColor(gray: 0.06, alpha: 1)
            c.fill(ink)
            let image = try #require(c.makeImage())
            let body = ink.map { $0.applying(pixels) }
            var inputs: [(lines: [CGRect], times: [CGRect])] = [([], [])]
            if !body.isEmpty { inputs.append((body, [])) }
            if incoming, scale == 1, length == 747 {
                inputs.append((body.map { $0.insetBy(dx: 1, dy: 1) }, []))
            }
            if let clock, let tile = nested.first {
                // A timestamp can identify the sender even if OCR misreads the portrait.
                let time = clock.applying(pixels)
                inputs.append((body + [tile.insetBy(dx: 2, dy: 2).applying(pixels), time], [time]))
            }
            for (lines, times) in inputs {
                let regions = PrivacyScan.chatRegions(image, lines: lines, times: times)
                let sample = "width=\(length), ink=\(ink.count), lines=\(lines.count), times=\(times.count)"
                if let expected {
                    let target = expected.applying(pixels).insetBy(dx: 1, dy: 1)
                    #expect(regions.count == 1 && regions.first?.contains(target) == true, "\(sample)")
                } else {
                    #expect(regions.isEmpty, "\(sample)")
                }
                #expect(!regions.contains { mask in body.contains { $0.intersects(mask) } }, "\(sample)")
            }
        }

        // At 1× the width cutoff falls between 746 and 747 points, at 2× one point later.
        let cutoff = scale == 1 ? 747 : 748
        for length in [cutoff - 1, cutoff] { try scan(length, ink: words, expected: avatar) }
        let labels = [box(79, 24, 90, 16)] + words.suffix(2)
        try scan(751, ink: labels, window: box(5, 5, 822, 54), expected: avatar)

        guard incoming && scale == 1 else { return }
        try scan(160, ink: [box(79, 24, 110, 16)], expected: avatar)
        // Empty search field, labels at the ends, sparse toolbar and progress bar.
        try scan(751, ink: [])
        try scan(751, ink: [box(79, 24, 90, 16), box(780, 24, 16, 16)])
        try scan(751, ink: [box(79, 24, 90, 16), box(677, 24, 110, 16)])
        try scan(751, ink: [79, 343, 687].map { box($0, 24, 43, 16) })
        try scan(751, ink: [box(78, 28, 699, 8)])
        try scan(751, ink: labels, avatarVisible: false)
        // A containing window must enclose both shapes.
        try scan(751, ink: labels, window: box(62, 6, 760, 52))
        // A window can enclose its own smaller sender and message.
        let inner = box(75, 15, 34, 34)
        try scan(751, ink: [box(126, 24, 80, 16)] + words.suffix(2),
                 nested: [inner, box(115, 15, 243, 34)], expected: inner)
        // A small embedded row can be as short as text, even with the reply offset.
        let small = box(75, 21, 15, 15)
        try scan(751, ink: [box(126, 29, 80, 7)] + words.suffix(2),
                 nested: [small, box(100, 25, 243, 15)], expected: small)
        let sender = box(75, 22, 18, 18)
        try scan(751, ink: [box(105, 29, 8, 8)] + words.suffix(2),
                 nested: [sender, box(100, 24, 18, 18)], clock: box(123, 35, 18, 7), expected: sender)
    }

    @Test(arguments: [false, true], [1, 2])
    func desktopChatWithMediaAndNoMessageText(dark: Bool, scale: Int) throws {
        // Exercise both a near-full-height frame and one separated only by its
        // translucent edge. The avatar touches the right window edge in each case.
        for inset: CGFloat in [28, 64] {
            try checkDesktopChat(dark: dark, scale: scale, inset: inset)
        }
    }

    private func checkDesktopChat(dark: Bool, scale: Int, inset: CGFloat) throws {
        let width = 1200, height = 820
        let c = try #require(CGContext(data: nil, width: width * scale, height: height * scale,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: CGFloat(height * scale))
        c.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        func fill(_ rect: CGRect, _ gray: CGFloat, radius: CGFloat = 0) {
            c.setFillColor(gray: gray, alpha: 1)
            c.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.fillPath()
        }
        let chat = dark ? 0.12 : 0.93
        let ink = dark ? 0.95 : 0.05
        let window = CGRect(x: 32, y: inset, width: 1136, height: CGFloat(height) - 2 * inset)
        c.clip(to: window)
        fill(window, dark ? 0.22 : 0.8)
        fill(CGRect(x: 32, y: inset, width: 80, height: window.height), 0.33)
        fill(CGRect(x: 422, y: inset, width: 746, height: window.height), chat)
        let profile = CGRect(x: 48, y: 96, width: 48, height: 48)
        let incoming = CGRect(x: 448, y: 204, width: 48, height: 48)
        let outgoing = CGRect(x: 1130, y: 448, width: 48, height: 48)
        for avatar in [profile, incoming, outgoing] {
            fill(avatar, ink, radius: 7)
            fill(avatar.insetBy(dx: 11, dy: 11), 0.42, radius: 8)
        }
        let buttons = [184, 248, 312].map { CGRect(x: 59, y: $0, width: 26, height: 26) }
        for button in buttons { fill(button, 0.7, radius: 6) }
        let contacts = [170, 256, 342, 428, 514].map { CGRect(x: 130, y: $0, width: 48, height: 48) }
        fill(CGRect(x: 112, y: 238, width: 310, height: 86), 0.5)
        let names = contacts.map { CGRect(x: 198, y: $0.minY + 2, width: 90, height: 13) }
        for row in contacts { fill(row, ink, radius: 5) }
        let sticker = CGRect(x: 533, y: 219, width: 114, height: 124)
        let photo = CGRect(x: 812, y: 448, width: 300, height: 182)
        fill(sticker, 0.55, radius: 30)
        fill(photo, 0.38, radius: 7)
        fill(CGRect(x: 850, y: 503, width: 48, height: 48), 0.85)
        let image = try #require(c.makeImage())
        let pixels = CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale))
        // OCR sometimes returns the contacts icon as a short line next to a name.
        let lines = (names + [buttons[1]]).map { $0.applying(pixels) }
        let regions = PrivacyScan.chatRegions(image, lines: lines)
        for box in [profile, incoming, outgoing] + contacts {
            let visible = box.intersection(window).insetBy(dx: 2, dy: 2).applying(pixels)
            #expect(regions.contains { $0.contains(visible) }, "missed avatar at \(box.origin)")
        }
        for name in names {
            #expect(regions.contains { $0.contains(name.applying(pixels)) })
        }
        for box in buttons + [sticker, photo] {
            #expect(!regions.contains { $0.intersects(box.applying(pixels)) }, "unexpected mask at \(box.origin)")
        }
    }

    @Test(arguments: [100, 52], [true, false])
    func singleShortRowKeepsBothAvatarEdges(height: Int, incoming: Bool) throws {
        let c = try #require(CGContext(data: nil, width: 800, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let y = height == 100 ? 24 : 4
        let avatar = CGRect(x: incoming ? 16 : 740, y: y, width: 44, height: 44)
        let message = CGRect(x: incoming ? 74 : 606, y: y, width: 120, height: 44)
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        c.setFillColor(gray: 0.1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 800, height: height))
        c.setFillColor(gray: 0.8, alpha: 1)
        c.fill([avatar, message])
        let image = try #require(c.makeImage())
        let regions = PrivacyScan.chatRegions(image, lines: [])
        #expect(regions.count == 1)
        #expect(regions.first?.contains(avatar) == true)
    }

    @Test(arguments: [true, false])
    func singleRowIsNotAWindowFrame(incoming: Bool) throws {
        // The center scan line crosses the message. Its top and bottom
        // edges are equally far from the crop, but do not span the window.
        func check(width: Int, bubble: Int, gap: Int = 14, inset: Int = 4, scale: Int = 1,
                   slope: Int = 1, plateau: Int? = nil, horizontal: Bool = false, tinted: Bool = false) throws {
            let height = 44 + 2 * inset
            let c = try #require(CGContext(data: nil, width: width * scale, height: height * scale,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let pixels = CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale))
            c.concatenate(pixels)
            let avatar = CGRect(x: incoming ? 16 : width - 60, y: inset, width: 44, height: 44)
            let start = incoming ? 60 + gap : width - 60 - gap - bubble
            let message = CGRect(x: start, y: inset, width: bubble, height: 44)
            for y in 0..<height {
                let fade = slope * min(y, height - 1 - y, plateau ?? height)
                let gray = tinted ? 0.2 + min(0.5, CGFloat(fade) / 140) : 0.3
                c.setFillColor(gray: gray, alpha: CGFloat(50 + fade) / 255)
                c.fill(CGRect(x: 0, y: y, width: width, height: 1))
            }
            if horizontal {
                let colors = [0.0, 0.08, 0.0].map { CGColor(gray: 0.3, alpha: $0) }
                let fill = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil))
                c.drawLinearGradient(fill, start: .zero, end: CGPoint(x: width, y: 0), options: [])
            }
            c.setFillColor(gray: 0.8, alpha: 1)
            c.fill([avatar, message])
            let image = try #require(c.makeImage())
            let regions = PrivacyScan.chatRegions(image, lines: [])
            #expect(regions.count == 1, "width=\(width) bubble=\(bubble)")
            #expect(regions.first?.contains(avatar.applying(pixels)) == true)
            #expect(!regions.contains { $0.intersects(message.applying(pixels)) })
        }
        // A narrow gap, a smooth fade and a plateau at the first tile
        // can each make the row look like an unbroken window edge.
        try check(width: 320, bubble: 120)
        try check(width: 320, bubble: 242, gap: 2, inset: 10, slope: 0)
        try check(width: 320, bubble: 180, inset: 4, scale: 2, slope: 4)
        try check(width: 320, bubble: 180, inset: 10, slope: 4, plateau: 10)
        try check(width: 320, bubble: 230, inset: 16, scale: 2, slope: 4,
                  plateau: 17, horizontal: true, tinted: true)
        try check(width: 800, bubble: 670, horizontal: true)
        try check(width: 1200, bubble: 1070, inset: 8, scale: 2, slope: 0)
    }

    @Test(arguments: [true, false], [1, 2])
    func faintRowOnAShadedBackground(incoming: Bool, scale: Int) throws {
        // These tiles have only a few levels of opacity contrast. Their
        // vertical edges, including the space between them, are still visible.
        func check(inset: Int, slope: Int, opacity: CGFloat) throws {
            let height = 44 + 2 * inset
            let avatar = CGRect(x: incoming ? inset : 276 - inset, y: inset, width: 44, height: 44)
            let reply = CGRect(x: incoming ? inset + 58 : inset, y: inset, width: 262 - 2 * inset, height: 44)
            try checkShadedRow(width: 320, height: height, scale: scale, avatar: avatar, reply: reply,
                               gray: 0.97, opacity: opacity, shade: 0.14, margin: 20) { y in
                let fade = CGFloat(slope * min(y, height - 1 - y, inset + 1))
                return (0.2 + min(0.5, fade / 140), (50 + fade) / 255)
            }
        }
        try check(inset: 8, slope: 4, opacity: 0.1)
        if !incoming && scale == 2 { try check(inset: 14, slope: 5, opacity: 0.05) }
    }

    @Test(arguments: [true, false], [1, 2])
    func gapOutsideTheMiddleStrip(incoming: Bool, scale: Int) throws {
        // The space next to the avatar can be wholly outside the center
        // strip, or straddle the cutoff with just one edge inside it.
        func check(width: Int, inset: Int, tileWidth: Int, tileHeight: Int, gap: Int,
                   base: Int, slope: Int, shade: CGFloat, opacity: CGFloat, radius: CGFloat = 0) throws {
            let height = tileHeight + 2 * inset
            let offset = tileWidth + gap
            let avatar = CGRect(x: incoming ? inset : width - inset - tileWidth,
                                y: inset, width: tileWidth, height: tileHeight)
            let reply = CGRect(x: incoming ? inset + offset : inset, y: inset,
                               width: width - inset * 2 - offset, height: tileHeight)
            let gray: CGFloat = opacity == 1 ? 0.8 : 0.97
            try checkShadedRow(width: width, height: height, scale: scale, avatar: avatar, reply: reply,
                               gray: gray, opacity: opacity, shade: shade, margin: inset, radius: radius) { y in
                let fade = slope * min(y, height - 1 - y, inset + 1)
                return (0.3, CGFloat(base + fade) / 255)
            }
        }

        let tiles: [(Int, CGFloat)] = [(5, 1), (6, 0.06), (7, 0.08), (8, 1), (8, 0.06), (8, 0.08)]
        for (tileWidth, opacity) in tiles {
            try check(width: 240, inset: 10, tileWidth: tileWidth, tileHeight: 44, gap: 4,
                      base: 50, slope: 4, shade: 0.1, opacity: opacity)
        }
        // Rounding in the gradient can lower both corner samples by one.
        try check(width: 280, inset: 10, tileWidth: 8, tileHeight: 44, gap: 4,
                  base: 50, slope: 4, shade: 0.1, opacity: 0.06)
        // The edge of a rounded portrait shifts toward the message a
        // few pixels below its top. Retain the gap in either orientation.
        for radius: CGFloat in [0, 6, 12] {
            try check(width: 320, inset: 38, tileWidth: 24, tileHeight: 24, gap: 2,
                      base: 32, slope: 2, shade: 0.09, opacity: 1, radius: radius)
        }
    }

    @Test(arguments: [true, false], [1, 2])
    func roundPortraitBesideAnOffsetReply(incoming: Bool, scale: Int) throws {
        // The interior of a circle is not another gap. Its curved rim
        // can cross the same column twice near the side of the crop.
        let avatar = CGRect(x: incoming ? 4 : 292, y: 9, width: 24, height: 24)
        let reply = CGRect(x: incoming ? 31 : 4, y: 10, width: 285, height: 24)
        try checkShadedRow(width: 320, height: 40, scale: scale, avatar: avatar, reply: reply,
                           gray: 0.97, opacity: 1, shade: 0.12, margin: 4, radius: 12) { _ in
            (0.18, 50.0 / 255)
        }
    }

    @Test(arguments: [true, false], [1, 2])
    func neighbouringTextBesideASingleReply(incoming: Bool, scale: Int) throws {
        // A timestamp adds a second gap. Fragments from adjacent rows
        // can also reach the crop on either side of the relevant gap.
        let avatar = CGRect(x: incoming ? 38 : 258, y: 38, width: 24, height: 24)
        func check(replyWidth: Int, marks: [CGRect], otherAvatar: CGRect? = nil) throws {
            let reply = CGRect(x: incoming ? 64 : 256 - replyWidth, y: 38, width: replyWidth, height: 24)
            try checkShadedRow(width: 320, height: 100, scale: scale, avatar: avatar, reply: reply,
                               gray: 0.8, opacity: 1, shade: 0.09, margin: 38, marks: marks, otherAvatar: otherAvatar) { y in
                (0.3, CGFloat(32 + 2 * min(y, 99 - y, 39)) / 255)
            }
        }
        for x in [100, incoming ? 62 : 256] {
            for height in [3, 10, 16] {
                let mark = CGRect(x: x, y: 0, width: 10, height: height)
                try check(replyWidth: 218, marks: [mark, mark.offsetBy(dx: 0, dy: 100 - mark.height)])
            }
        }
        // Both quarter points can hit ink at the same height without
        // an actual horizontal line connecting the two words.
        let fragments = [
            CGRect(x: incoming ? 62 : 234, y: 0, width: 24, height: 10),
            CGRect(x: incoming ? 235 : 69, y: 0, width: 16, height: 10)
        ]
        try check(replyWidth: 218, marks: fragments)
        try check(replyWidth: 218, marks: fragments + fragments.map { $0.offsetBy(dx: 0, dy: 90) })
        for height in [6, 10] {
            let time = CGRect(x: incoming ? 266 : 38, y: 50 - height / 2, width: 16, height: height)
            try check(replyWidth: 180, marks: [time])
            let tail = CGRect(x: avatar.minX, y: 0, width: avatar.width, height: 13)
            try check(replyWidth: 150, marks: [time], otherAvatar: tail)
        }
    }

    @Test(arguments: [true, false], [1, 2])
    func clippedPortraitBesideTwoClearPixels(incoming: Bool, scale: Int) throws {
        // A short stroke crosses the gap at either end of the selection.
        // It must not turn into a fragment of the cropped portrait.
        let gap = 2 / scale
        let avatar = CGRect(x: incoming ? 10 : 222, y: 10, width: 8, height: 44)
        let markWidth = scale == 1 ? 10 : 8
        let x = incoming ? 18 + gap - markWidth : 222 - gap
        let mark = CGRect(x: x, y: 0, width: markWidth, height: 6)
        let other = mark.offsetBy(dx: 0, dy: 58)
        let aligned = CGRect(x: avatar.minX, y: 0, width: avatar.width, height: 6)
        var samples: [(Int, [CGRect], CGRect?)] = [
            (-1, [mark], nil), (1, [other], nil), (0, [mark, other], nil), (0, [], aligned)
        ]
        if incoming && scale == 1 {
            // The top five rows of a rounded portrait stop one pixel short
            // of the inner edge. The outer edge still lines up with the row.
            samples.append((0, [], CGRect(x: 10, y: 59, width: 7, height: 5)))
        }
        for (offset, marks, otherAvatar) in samples {
            let reply = CGRect(x: incoming ? 18 + gap : 10, y: 10 + offset, width: 212 - gap, height: 44)
            try checkShadedRow(width: 240, height: 64, scale: scale, avatar: avatar, reply: reply,
                               gray: 0.8, opacity: 1, shade: 0.1, margin: 10, marks: marks,
                               otherAvatar: otherAvatar) { y in
                (0.3, CGFloat(50 + 2 * min(y, 63 - y, 11)) / 255)
            }
        }
    }

    @Test(arguments: [true, false], [1, 2])
    func openColumnBetweenOffsetTiles(incoming: Bool, scale: Int) throws {
        // The reply is offset one point from the visible part of the portrait.
        // A clear column still separates them all the way across the crop.
        let avatar = CGRect(x: incoming ? 8 : 296, y: 8, width: 16, height: 32)
        let reply = CGRect(x: incoming ? 27 : 8, y: 7, width: 285, height: 32)
        let word = reply.insetBy(dx: reply.width * 0.3, dy: reply.height * 0.3)
        let stroke = CGRect(x: avatar.minX - 1, y: 0, width: avatar.width + 2, height: 3)
        for text in [nil, word] {
            for marks in [[], [stroke, stroke.offsetBy(dx: 0, dy: 45)]] {
                try checkShadedRow(width: 320, height: 48, scale: scale, avatar: avatar, reply: reply,
                                   gray: 0.97, opacity: 0.2, shade: 0.05, margin: 8, text: text, marks: marks) { y in
                    (0.3, CGFloat(50 + 4 * min(y, 47 - y, 9)) / 255)
                }
            }
        }
    }

    private func checkShadedRow(width: Int, height: Int, scale: Int, avatar: CGRect, reply: CGRect,
                                gray: CGFloat, opacity: CGFloat, shade: CGFloat, margin: Int, radius: CGFloat = 0,
                                text: CGRect? = nil, marks: [CGRect] = [], otherAvatar: CGRect? = nil,
                                background: (Int) -> (gray: CGFloat, alpha: CGFloat)) throws {
        let c = try #require(CGContext(data: nil, width: width * scale, height: height * scale,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let pixels = CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale))
        c.concatenate(pixels)
        for y in 0..<height {
            let color = background(y)
            c.setFillColor(gray: color.gray, alpha: color.alpha)
            c.fill(CGRect(x: 0, y: y, width: width, height: 1))
        }
        let colors = [0, shade, shade, 0].map { CGColor(gray: 0.3, alpha: $0) }
        let stop = CGFloat(margin) / CGFloat(width)
        let fill = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray,
                                           locations: [0, stop, 1 - stop, 1]))
        c.drawLinearGradient(fill, start: .zero, end: CGPoint(x: width, y: 0), options: [])
        c.setFillColor(gray: gray, alpha: opacity)
        if radius > 0 {
            c.addPath(CGPath(roundedRect: avatar, cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.fillPath()
            c.fill(reply)
        } else {
            c.fill([avatar, reply])
        }
        if !marks.isEmpty { c.fill(marks) }
        if let otherAvatar { c.fill(otherAvatar) }
        func imageRect(_ rect: CGRect) -> CGRect {
            rect.offsetBy(dx: 0, dy: CGFloat(height) - 2 * rect.midY).applying(pixels)
        }
        var labels = [CGRect]()
        if let text {
            c.setFillColor(gray: 0.05, alpha: 0.85)
            c.fill(text)
            labels.append(imageRect(text))
        }
        let portraits = [avatar, otherAvatar].compactMap { $0 }.map(imageRect)
        try checkPortraits(in: c, avatars: portraits, reply: imageRect(reply), lines: labels)
    }

    @Test(arguments: [true, false], [1, 2])
    func portraitBesideATallMargin(incoming: Bool, scale: Int) throws {
        // Just beyond a quarter of the crop, top and bottom margins can
        // both escape the center scan. The side edges stop at the row.
        for (width, side, tile, inset, margin) in [(240, 44, 5, 23, 16), (240, 44, 5, 23, 24),
                                                  (320, 68, 8, 35, 16)] {
            let height = side + 2 * inset
            let c = try #require(CGContext(data: nil, width: width * scale, height: height * scale,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let pixels = CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale))
            c.concatenate(pixels)
            if !incoming {
                c.translateBy(x: CGFloat(width), y: 0)
                c.scaleBy(x: -1, y: 1)
            }
            func imageRect(_ rect: CGRect) -> CGRect {
                let dx = incoming ? 0 : CGFloat(width) - 2 * rect.midX
                return rect.offsetBy(dx: dx, dy: CGFloat(height) - 2 * rect.midY).applying(pixels)
            }
            let avatar = CGRect(x: margin, y: inset, width: tile, height: side)
            let start = margin + tile + 4
            let reply = CGRect(x: start, y: inset, width: width - start - margin, height: side)
            for slope in [1, 3] {
                func check(_ marks: [CGRect], beside bubble: CGRect? = nil, mirror: Bool = true) throws {
                    let message = bubble ?? reply
                    c.clear(CGRect(x: 0, y: 0, width: width, height: height))
                    for x in 0..<width {
                        let fade = slope * min(margin, x, width - 1 - x)
                        c.setFillColor(gray: 0.3, alpha: CGFloat(50 + fade) / 255)
                        c.fill(CGRect(x: x, y: 0, width: 1, height: height))
                    }
                    c.setFillColor(gray: 0.8, alpha: 1)
                    let mirrored = mirror ? marks.map { $0.offsetBy(dx: 0, dy: CGFloat(height) - 2 * $0.midY) } : []
                    c.fill([message] + marks + mirrored)
                    if !incoming && tile == 5 && marks.isEmpty {
                        // A rounded scroll thumb in the same position must stay visible.
                        c.setFillColor(gray: 0.5, alpha: message.minY == avatar.minY ? 0.65 : 0.1)
                        c.addPath(CGPath(roundedRect: avatar, cornerWidth: 1, cornerHeight: 1, transform: nil))
                        c.fillPath()
                        let control = try #require(c.makeImage())
                        #expect(PrivacyScan.chatRegions(control, lines: []).isEmpty)
                        c.setFillColor(gray: 0.8, alpha: 1)
                    }
                    c.fill(avatar)
                    try checkPortraits(in: c, avatars: [imageRect(avatar)], reply: imageRect(message))
                }
                for offset in [-1, 0, 1] {
                    let message = reply.offsetBy(dx: 0, dy: CGFloat(offset))
                    try check([], beside: message)
                    try check([CGRect(x: 100, y: 0, width: 10, height: 3)], beside: message)
                }
                // A badge can cross the middle of a gap without joining
                // the two tiles. A shorter reply on a neighbouring row
                // can also leave a second segment of the portrait edge.
                let widerGap = CGRect(x: reply.minX + 10, y: reply.minY,
                                      width: reply.width - 10, height: reply.height)
                try check([CGRect(x: avatar.maxX + 4, y: avatar.minY + 1, width: 6, height: 5)], beside: widerGap)
                try check([CGRect(x: avatar.minX, y: 0, width: avatar.width, height: 13),
                           CGRect(x: widerGap.minX, y: 0, width: widerGap.width, height: 4)], beside: widerGap)
                // An offset word at the top must not change the horizontal
                // bounds of the portrait, even when they have equal widths.
                for extra in [0, 1] {
                    let word = CGRect(x: margin + 1 - extra, y: 0, width: tile + extra, height: 13)
                    try check([word])
                }
                if tile == 5 && margin == 16 {
                    // A timestamp restores the opposite margin even when
                    // the reply does not cross the middle half of the row.
                    let short = CGRect(x: 35, y: 23, width: 105, height: 44)
                    let stamp = CGRect(x: 212, y: 40, width: 12, height: 10)
                    let tail = CGRect(x: 16, y: 0, width: 5, height: 13)
                    try check([tail, stamp], beside: short)
                    // An isolated stroke can briefly align with the far
                    // margin. It still does not form a continuous pane.
                    for x in [167, 218] {
                        let stroke = CGRect(x: x, y: 10, width: 6, height: 14)
                        try check([tail, stamp, stroke], beside: short, mirror: false)
                    }
                }
                // A second word can line up with the avatar, its gap
                // or the reply, while the first covers the middle column.
                let middle = CGRect(x: width / 2 - 5, y: 0, width: 10, height: 12)
                for edge in [avatar.maxX - 10, avatar.maxX, reply.minX] {
                    try check([middle, CGRect(x: edge, y: 0, width: 10, height: 12)])
                }
            }
        }
    }

    private func checkPortraits(in c: CGContext, avatars: [CGRect], reply: CGRect, lines: [CGRect] = []) throws {
        let image = try #require(c.makeImage())
        let regions = PrivacyScan.chatRegions(image, lines: lines)
        #expect(regions.count == avatars.count)
        for avatar in avatars {
            #expect(regions.contains { $0.contains(avatar) })
        }
        #expect(!regions.contains { $0.intersects(reply) })
    }

    @Test(arguments: [true, false])
    func narrowGapBesideAnOffsetBubble(incoming: Bool) throws {
        // The edge of a tall bubble can resemble a window border. A small
        // timestamp opposite the avatar can even suggest symmetric margins.
        func check(height: Int, top: Int, radius: CGFloat, bubble: CGRect, stamp: Bool = false) throws {
            let c = try #require(CGContext(data: nil, width: 1760, height: height * 2, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.translateBy(x: 0, y: CGFloat(height * 2))
            c.scaleBy(x: 2, y: -2)
            func gradient(_ alphas: [CGFloat], to end: CGPoint) throws {
                let colors = alphas.map { CGColor(gray: 0.3, alpha: $0) }
                let fill = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil))
                c.drawLinearGradient(fill, start: .zero, end: end, options: [.drawsAfterEndLocation])
            }
            try gradient([0.09, 0.22, 0.09], to: CGPoint(x: 0, y: height))
            if stamp { try gradient([0, 0.06, 0], to: CGPoint(x: 880, y: 0)) }
            let avatar = CGRect(x: incoming ? 16 : 820, y: top, width: 44, height: 44)
            let message = incoming ? bubble : bubble.offsetBy(dx: 880 - bubble.maxX - bubble.minX, dy: 0)
            for (box, corner, gray) in [(avatar, radius, 0.8), (message, 11, 0.58)] {
                c.setFillColor(gray: gray, alpha: 1)
                c.addPath(CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil))
                c.fillPath()
            }
            let time = CGRect(x: incoming ? 852 : 16, y: height / 2 - 6, width: 12, height: 12)
            if stamp {
                c.setFillColor(gray: 0.55, alpha: 1)
                c.fill(time)
            }
            let image = try #require(c.makeImage())
            let pixels = CGAffineTransform(scaleX: 2, y: 2)
            let word = CGRect(x: message.minX + 14, y: message.midY - 9, width: 90, height: 18)
            for ocr in [false, true] {
                let times = stamp && ocr ? [time.applying(pixels)] : []
                let lines = ocr ? [word.applying(pixels)] + times : []
                let regions = PrivacyScan.chatRegions(image, lines: lines, times: times)
                #expect(regions.contains { $0.contains(avatar.applying(pixels).insetBy(dx: 1, dy: 1)) },
                        "height=\(height) ocr=\(ocr)")
                #expect(!regions.contains { $0.intersects(message.applying(pixels)) })
                if stamp { #expect(!regions.contains { $0.intersects(time.applying(pixels)) }) }
            }
        }
        try check(height: 90, top: 26, radius: 12, bubble: CGRect(x: 70, y: 20, width: 420, height: 60))
        try check(height: 108, top: 6, radius: 12, bubble: CGRect(x: 70, y: 6, width: 420, height: 86))
        try check(height: 68, top: 8, radius: 9, bubble: CGRect(x: 72, y: 8, width: 280, height: 52), stamp: true)
    }

    @Test(arguments: [true, false])
    func croppedPortraitOutsideTheMiddleOfAShortRow(incoming: Bool) throws {
        func check(width: Int, height: Int, face: CGRect, message: CGRect,
                   horizontal: Bool = false, vertical: Bool = false, panel: CGFloat? = nil,
                   shadow: Bool = false, opacity: CGFloat = 1) throws {
            let c = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.translateBy(x: 0, y: CGFloat(height))
            c.scaleBy(x: 1, y: -1)
            if shadow {
                for y in 0..<height {
                    let fade = min(3, y, height - 1 - y)
                    c.setFillColor(gray: 0, alpha: CGFloat(30 + fade) / 255)
                    c.fill(CGRect(x: 0, y: y, width: width, height: 1))
                }
            } else {
                for x in 0..<width {
                    let fade = horizontal ? min(x, width - 1 - x) / 4 : 0
                    c.setFillColor(gray: 0.3, alpha: CGFloat(50 + fade) / 255)
                    c.fill(CGRect(x: x, y: 0, width: 1, height: height))
                }
            }
            if vertical {
                let colors = [0, 0.08, 0].map { CGColor(gray: 0.3, alpha: $0) }
                let fill = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil))
                c.drawLinearGradient(fill, start: .zero, end: CGPoint(x: 0, y: height), options: [])
            }
            if let panel {
                c.setFillColor(gray: 0.5, alpha: panel)
                c.fill(CGRect(x: 0, y: (height - 48) / 2, width: width, height: 48))
            }
            func placed(_ box: CGRect) -> CGRect {
                incoming ? box : box.offsetBy(dx: CGFloat(width) - box.maxX - box.minX, dy: 0)
            }
            let avatar = placed(face), bubble = placed(message)
            c.setFillColor(gray: 0.8, alpha: opacity)
            c.fill([avatar, bubble])
            let image = try #require(c.makeImage())
            let word = placed(CGRect(x: message.minX + 11, y: message.midY - 7, width: 30, height: 14))
            for lines in [[], [word]] {
                let masks = PrivacyScan.chatRegions(image, lines: lines)
                #expect(masks.contains { $0.contains(avatar.insetBy(dx: 1, dy: 1)) },
                        "avatar=\(avatar) bubble=\(bubble) lines=\(lines.count)")
                #expect(!masks.contains { $0.intersects(bubble) })
            }
        }
        // The middle scan crosses only the message, missing the portrait.
        let shifted = CGRect(x: 16, y: 2, width: 44, height: 44)
        try check(width: 320, height: 96, face: shifted,
                  message: CGRect(x: 70, y: 24, width: 230, height: 48), horizontal: true)
        try check(width: 320, height: 96, face: shifted,
                  message: CGRect(x: 70, y: 24, width: 180, height: 48), horizontal: true, vertical: true)
        // Only eight pixels remain. The four-pixel gap is near the crop edge.
        for vertical in [false, true] {
            try check(width: 240, height: 64, face: CGRect(x: 0, y: 10, width: 8, height: 44),
                      message: CGRect(x: 12, y: 10, width: 212, height: 44), vertical: vertical)
        }
        try check(width: 240, height: 96, face: CGRect(x: 0, y: 2, width: 8, height: 44),
                  message: CGRect(x: 12, y: 24, width: 212, height: 48), horizontal: true, vertical: true)
        // A real pane can be barely taller than its contents.
        // Keep the avatar even when the panel is translucent enough
        // to resemble the shadow along a rounded corner.
        for alpha: CGFloat in [0.25, 0.32, 0.36, 0.8] {
            try check(width: 320, height: 64, face: CGRect(x: 16, y: 10, width: 44, height: 44),
                      message: CGRect(x: 72, y: 10, width: 120, height: 44), panel: alpha)
        }
        try check(width: 320, height: 60, face: CGRect(x: 16, y: 7, width: 46, height: 46),
                  message: CGRect(x: 74, y: 7, width: 120, height: 46), panel: 0.8, shadow: true)
        // Neither the image edge nor the center ray has to cross the portrait.
        try check(width: 240, height: 80, face: CGRect(x: 1, y: 18, width: 12, height: 44),
                  message: CGRect(x: 17, y: 18, width: 205, height: 44))
        try check(width: 240, height: 64, face: CGRect(x: 2, y: 10, width: 8, height: 44),
                  message: CGRect(x: 14, y: 10, width: 212, height: 44))
        try check(width: 480, height: 96, face: CGRect(x: 60, y: 2, width: 44, height: 44),
                  message: CGRect(x: 110, y: 24, width: 350, height: 48), horizontal: true)
        // With translucent content a drop in alpha still reveals the gap.
        for y in [20, 24] {
            try check(width: 240, height: 96, face: CGRect(x: 0, y: 0, width: 8, height: 44),
                      message: CGRect(x: 12, y: y, width: 212, height: 48),
                      horizontal: true, vertical: true, opacity: 0.2)
        }
    }

    @Test func croppedPortraitOnTheFirstColumnInsideTheFrame() throws {
        // The translucent pane has one flat column separating
        // its sharp border from the last five pixels of the portrait.
        let width = 800, height = 320
        let c = try #require(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        c.setBlendMode(.copy)
        func draw(_ tiles: [CGRect], inset: Int = 16, highlight: CGRect? = nil) {
            c.setFillColor(gray: 0.3, alpha: 82.0 / 255)
            c.fill(CGRect(x: 0, y: 0, width: width, height: height))
            if let highlight {
                c.setFillColor(gray: 0.3, alpha: 140.0 / 255)
                c.fill(highlight)
            }
            for d in 0..<inset {
                c.setFillColor(gray: 0.3, alpha: CGFloat(32 + 2 * d) / 255)
                c.fill(CGRect(x: d, y: 0, width: 1, height: height))
                c.fill(CGRect(x: width - 1 - d, y: 0, width: 1, height: height))
            }
            c.setFillColor(gray: 0.8, alpha: 1)
            c.fill(tiles)
        }
        for inset in [4, 16] {
            let x = inset + 1
            for incoming in [true, false] {
                let face = CGRect(x: incoming ? x : width - x - 5, y: 20, width: 5, height: 44)
                let reply = CGRect(x: incoming ? x + 19 : width - x - 145, y: 20, width: 126, height: 44)
                // A selected row can differ in opacity from the pane's middle.
                for stripe in [nil, CGRect(x: 0, y: 18, width: width, height: 48)] {
                    draw([face, reply], inset: inset, highlight: stripe)
                    try checkPortraits(in: c, avatars: [face], reply: reply)
                }
            }
        }
        let first = CGRect(x: 17, y: 20, width: 5, height: 44)
        let faces = [first, first.offsetBy(dx: 0, dy: 225)]
        draw(faces)
        checkContactMasks(in: try #require(c.makeImage()), faces: faces)
        // The name and preview remain visible when all three horizontal
        // probes through the pane would hit a portrait.
        let rows = [60, 140, 220].map { CGRect(x: 17, y: $0, width: 5, height: 44) }
        draw(rows)
        checkContactMasks(in: try #require(c.makeImage()), faces: rows)
        let short = try #require(c.makeImage()?.cropping(to: CGRect(x: 0, y: 44, width: width, height: 76)))
        checkContactMasks(in: short, faces: [rows[0].offsetBy(dx: 0, dy: -44)])
    }

    @Test func croppedContactOnAGradualFade() throws {
        // Both margins appear equal at the portrait. A two-pixel gradient
        // is enough to suggest a frame even without a sharp border.
        let width = 800, height = 320
        let c = try #require(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        c.setBlendMode(.copy)
        // Keep each individual step below the edge threshold, even
        // when the rate changes next to the portrait.
        for (inset, step, rise, last) in [(1, 4, 4, 4), (2, 4, 7, 3), (2, 4, 3, 7), (3, 6, 6, 6), (8, 4, 4, 4)] {
            for x in 0..<width {
                let depth = x < width - inset ? x : width - 1 - x
                let alpha = 32 + step * min(depth, inset - 1)
                    + (depth >= inset ? rise : 0) + (depth > inset ? last : 0)
                c.setFillColor(gray: 0.3, alpha: CGFloat(alpha) / 255)
                c.fill(CGRect(x: x, y: 0, width: 1, height: height))
            }
            let face = CGRect(x: inset, y: 140, width: 5, height: 44)
            c.setFillColor(gray: 0.8, alpha: 1)
            c.fill(face)
            let image = try #require(c.makeImage())
            // At eight pixels from the left only the short crop
            // has enough evidence to treat the edge as a divider.
            if inset < 8 { checkContactMasks(in: image, faces: [face]) }
            let crop = try #require(image.cropping(to: CGRect(x: 0, y: 122, width: width, height: 80)))
            checkContactMasks(in: crop, faces: [face.offsetBy(dx: 0, dy: -122)])
            if inset == 2 && rise == 7 {
                // One additional alpha level makes an isolated
                // pixel pass the edge threshold above the portrait.
                c.setFillColor(gray: 0.3, alpha: 44.0 / 255)
                c.fill(CGRect(x: 2, y: 5, width: 1, height: 1))
                checkContactMasks(in: try #require(c.makeImage()), faces: [face])
                // A horizontal edge alone cannot establish the two sides.
                c.clear(CGRect(x: 2, y: 0, width: width - 4, height: 2))
                checkContactMasks(in: try #require(c.makeImage()), faces: [face])
                c.clear(CGRect(x: 2, y: height - 2, width: width - 4, height: 2))
                checkContactMasks(in: try #require(c.makeImage()), faces: [face])
            }
        }
    }

    @Test func isolatedStepsDoNotEstablishAWindowCorner() throws {
        let width = 800, height = 320
        let face = CGRect(x: 2, y: 140, width: 5, height: 44)
        for vertical in [false, true] {
            let c = try gradientPane(width: width, height: height) { x, y in
                let base = [32, 36, 43, 46][min(3, x)]
                return base + (vertical ? 2 * min(y, 6) : 0)
            }
            func mark(_ x: Int, _ y: Int, _ alpha: Int) {
                c.setFillColor(gray: 0.3, alpha: CGFloat(alpha) / 255)
                c.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
            // A sharp edge at the far side lines up with the portrait.
            for y in 0..<height {
                mark(width - 3, y, 46 + (vertical ? 2 * min(y, height - 1 - y, 6) : 0))
            }
            c.setFillColor(gray: 0.8, alpha: 1)
            c.fill(face)
            if vertical {
                // A local dip followed by a rise moves the detectable
                // edge outward by one column without a horizontal frame.
                mark(2, 6, 50)
                mark(2, 7, 56)
            } else {
                // One pixel at the portrait can look like a turn.
                mark(3, 139, 52)
                checkContactMasks(in: try #require(c.makeImage()), faces: [face])
                mark(3, 139, 46)
                // A pair of specks can make the same turn far away.
                mark(2, 5, 44)
                mark(3, 6, 52)
            }
            checkContactMasks(in: try #require(c.makeImage()), faces: [face])
            c.clear(CGRect(x: 2, y: 0, width: width - 4, height: 2))
            checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        }
    }

    @Test func horizontalMarksAtApparentTurn() throws {
        let width = 800, height = 320
        let face = CGRect(x: 2, y: 140, width: 5, height: 44)
        for mode in 0...3 {
            let c = try gradientPane(width: width, height: height) { x, y in
                [32, 36, 43, 46][min(3, x)] + (mode == 0 && y < 4 ? 12 : 0)
            }
            func mark(_ x: Int, _ y: Int, _ alpha: Int, width: Int = 1) {
                c.setFillColor(gray: 0.3, alpha: CGFloat(alpha) / 255)
                c.fill(CGRect(x: x, y: y, width: width, height: 1))
            }
            for y in 0..<height { mark(width - 3, y, 46) }
            c.setFillColor(gray: 0.8, alpha: 1)
            c.fill(face)
            if mode == 3 {
                // A translucent title bar can turn inward by a pixel
                // without being connected to the portrait below.
                mark(3, 5, 60, width: 794)
                for y in 6..<18 { mark(2, y, 60, width: 795) }
                checkContactMasks(in: try #require(c.makeImage()), faces: [face])
                continue
            }
            if mode == 1 { mark(5, 3, 60, width: 496) }
            if mode == 2 {
                mark(6, 3, 60)
                mark(400, 1, 60)
            }
            checkContactMasks(in: try #require(c.makeImage()), faces: [face])
            mark(2, 5, 38)
            mark(2, 6, 44)
            checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        }
    }

    @Test(arguments: [2, 8])
    func headerDoesNotTouchCroppedPortrait(inset: Int) throws {
        let width = 320, height = 54, base = 32 + (inset + 1) * 4
        let face = CGRect(x: inset, y: 10, width: 5, height: 44)
        let fullWidth = inset == 8
        let c = try gradientPane(width: width, height: height) { x, _ in
            32 + min(inset + 1, x) * 4
        }
        c.setFillColor(gray: 0.3, alpha: CGFloat(base) / 255)
        c.fill(CGRect(x: width - inset - 1, y: 0, width: 1, height: height))
        // Two rows of background separate the header and portrait.
        // The portrait itself runs all the way to the bottom cut.
        if fullWidth {
            for y in 0..<8 {
                c.setFillColor(gray: 0.3, alpha: CGFloat(base + 6 + y) / 255)
                c.fill(CGRect(x: 0, y: y, width: width, height: 1))
            }
        } else {
            c.setFillColor(gray: 0.3, alpha: CGFloat(base + 14) / 255)
            c.fill(CGRect(x: inset + 1, y: 0, width: width - inset * 2 - 1, height: 8))
        }
        if fullWidth {
            c.setFillColor(gray: 0.8, alpha: 1)
            c.fill([CGRect(x: inset + 19, y: 13, width: 84, height: 14),
                    CGRect(x: inset + 19, y: 40, width: 110, height: 12)])
        }
        // A rounded end shifts the vertical edge one or two pixels inward.
        c.setFillColor(gray: 0.3, alpha: CGFloat(base) / 255)
        c.fill(face)
        c.setFillColor(gray: 0.3, alpha: CGFloat(base - 4) / 255)
        c.fill(CGRect(x: inset, y: 10, width: 1, height: 44))
        c.setFillColor(gray: 0.8, alpha: 1)
        c.addPath(CGPath(roundedRect: face, cornerWidth: 2, cornerHeight: 4, transform: nil))
        c.fillPath()
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        c.fill(face)
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        // The outline can cross a stripe horizontally, with no
        // vertical edge or just a single pixel of ink on that row.
        c.setFillColor(gray: 0.3, alpha: CGFloat(base - 4) / 255)
        c.fill(CGRect(x: inset, y: 30, width: 1, height: 1))
        c.setFillColor(gray: 0.3, alpha: CGFloat(base) / 255)
        c.fill(CGRect(x: inset + 1, y: 30, width: 4, height: 1))
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        c.setFillColor(gray: 0.8, alpha: 1)
        c.fill(CGRect(x: inset + 3, y: 30, width: 1, height: 1))
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        for dx in 0..<5 {
            c.setFillColor(gray: 0.3, alpha: CGFloat(base - 2 + dx * 6) / 255)
            c.fill(CGRect(x: inset + dx, y: 30, width: 1, height: 1))
        }
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        c.setFillColor(gray: 0.8, alpha: 1)
        c.fill(face)
        // The crop can leave only the last pixel of the first row.
        for dx in 0..<4 {
            c.setFillColor(gray: 0.3, alpha: CGFloat(dx == 0 ? base - 4 : base) / 255)
            c.fill(CGRect(x: inset + dx, y: 10, width: 1, height: 1))
            checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        }
        c.setFillColor(gray: 0.8, alpha: 1)
        c.fill(face)
        c.setFillColor(gray: 0.3, alpha: CGFloat(base - 4) / 255)
        c.fill([CGRect(x: inset, y: 10, width: 1, height: 1),
                CGRect(x: inset, y: 53, width: 1, height: 1)])
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        // A distinct stroke along the tile makes two parallel edges.
        c.setFillColor(gray: 0.6, alpha: 1)
        c.fill(CGRect(x: inset, y: 10, width: 1, height: 44))
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        c.setFillColor(gray: 0.3, alpha: CGFloat(base - 4) / 255)
        c.fill(CGRect(x: inset, y: 27, width: 1, height: 1))
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        // Here only the outline remains visible across the stripe.
        c.setFillColor(gray: 0.3, alpha: CGFloat(base) / 255)
        c.fill(CGRect(x: inset + 1, y: 29, width: 4, height: 6))
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        for opacity in [255, 100] {
            c.setFillColor(gray: 0.6, alpha: CGFloat(opacity) / 255)
            c.fill(CGRect(x: inset, y: 10, width: 1, height: 44))
            checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        }
    }

    @Test func fadedBarsAndContactsRemainSeparate() throws {
        for paired in [false, true] {
            let height = paired ? 72 : 57
            let c = try gradientPane(width: 320, height: height) { x, y in
                [32, 36, 40, 44][min(3, x)] - (x < 16 ? max(0, 8 - y) : 0)
            }
            c.setFillColor(gray: 0.3, alpha: 44.0 / 255)
            c.fill(CGRect(x: 317, y: 0, width: 1, height: height))
            c.setFillColor(gray: 0.3, alpha: 58.0 / 255)
            c.fill(CGRect(x: 3, y: paired ? 5 : 6, width: 315, height: 1))
            c.fill(CGRect(x: 2, y: paired ? 6 : 7, width: 316, height: paired ? 4 : 3))
            if paired {
                c.fill(CGRect(x: 2, y: 62, width: 316, height: 2))
                c.fill(CGRect(x: 3, y: 64, width: 315, height: 1))
            }
            let face = CGRect(x: 2, y: paired ? 14 : 13, width: 5, height: 44)
            c.setFillColor(gray: 0.8, alpha: 1)
            c.fill(face)
            checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        }
    }

    @Test func titleAndCroppedContactsDoNotFormAFrame() throws {
        let width = 320
        // A row reaching the cut and a header with a one-pixel turn.
        // Closely spaced rows can cover more than half of the column.
        for count in [1, 4] {
            let height = 18 + 54 * (count - 1) + 44
            let c = try gradientPane(width: width, height: height) { x, _ in
                [32, 36, 40, 44][min(3, x)]
            }
            c.setFillColor(gray: 0.3, alpha: 44.0 / 255)
            c.fill(CGRect(x: width - 3, y: 0, width: 1, height: height))
            c.setFillColor(gray: 0.3, alpha: 58.0 / 255)
            c.fill(CGRect(x: 3, y: 4, width: width - 5, height: 5))
            c.fill(CGRect(x: 2, y: 5, width: 1, height: 3))
            let faces = (0..<count).map { CGRect(x: 2, y: 18 + $0 * 54, width: 5, height: 44) }
            c.setFillColor(gray: 0.8, alpha: 1)
            c.fill(faces)
            checkContactMasks(in: try #require(c.makeImage()), faces: faces)
        }
    }

    @Test func offsetContactsDoNotFormOneCorner() throws {
        // Two straight segments a column apart have a clear gap between
        // them. Their separate ends cannot establish a window corner.
        let c = try gradientPane(width: 320, height: 144) { x, y in
            y == 0 ? 0 : 32 + 4 * min(x, 2)
        }
        c.setFillColor(gray: 0.3, alpha: 40.0 / 255)
        c.fill(CGRect(x: 318, y: 1, width: 1, height: 142))
        let faces = [CGRect(x: 1, y: 36, width: 5, height: 44),
                     CGRect(x: 2, y: 92, width: 5, height: 44)]
        let names = faces.map { CGRect(x: 20, y: $0.minY + 3, width: 84, height: 14) }
        let previews = faces.map { CGRect(x: 20, y: $0.minY + 30, width: 110, height: 12) }
        c.setFillColor(gray: 0.8, alpha: 1)
        c.fill(faces + names + previews)
        let masks = PrivacyScan.chatRegions(try #require(c.makeImage()), lines: names + previews)
        #expect(masks.count == 4)
        #expect((faces + names).allSatisfy { box in masks.contains { $0.contains(box) } })
        #expect(!previews.contains { line in masks.contains { $0.intersects(line) } })
    }

    @Test func shortContactBesideTransparentInset() throws {
        // At the portrait's column the transparent cut and the portrait
        // can add up to 90% of a short crop without forming a divider.
        let width = 320
        for (height, inset, bottom) in [(52, 2, false), (54, 8, false), (51, 2, true), (51, 8, true)] {
            let tint: CGFloat = bottom ? 0.3 : 0
            let c = try gradientPane(width: width, height: height, gray: tint) { x, _ in
                32 + 4 * min(x, inset + 1)
            }
            // The opposite margin ends with one sharp step.
            c.setFillColor(gray: tint, alpha: CGFloat(32 + 4 * (inset + 1)) / 255)
            c.fill(CGRect(x: width - inset - 1, y: 0, width: 1, height: height))
            c.clear(CGRect(x: inset, y: bottom ? height - inset : 0, width: width - inset * 2, height: inset))
            let face = CGRect(x: inset, y: bottom ? height - 45 : inset + 1, width: 5, height: 44)
            c.setFillColor(gray: 0.8, alpha: 1)
            c.fill(face)
            checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        }

        // Without a matching frame, the horizontal fade at the top
        // cannot turn the portrait below it into a full-height divider.
        let c = try gradientPane(width: width, height: 54) { x, _ in 32 + 4 * min(x, 3) }
        for y in 0..<8 {
            c.setFillColor(gray: 0, alpha: CGFloat(y * 8) / 255)
            c.fill(CGRect(x: 2, y: y, width: width - 4, height: 1))
        }
        let face = CGRect(x: 2, y: 10, width: 5, height: 44)
        c.setFillColor(gray: 0.8, alpha: 1)
        c.fill(face)
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
    }

    @Test func sidebarBesideTransparentPadding() throws {
        // The panel stops short of the image ends. Its outer divider
        // stays visible, one pixel away from the portrait.
        let c = try gradientPane(width: 320, height: 320) { _, _ in 0 }
        c.setFillColor(gray: 0.3, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 2, height: 320))
        c.setFillColor(gray: 0.3, alpha: 48.0 / 255)
        c.fill(CGRect(x: 2, y: 20, width: 318, height: 280))
        let face = CGRect(x: 3, y: 140, width: 44, height: 44)
        c.setFillColor(gray: 0.8, alpha: 1)
        c.fill([face, CGRect(x: 61, y: 143, width: 84, height: 14),
                CGRect(x: 61, y: 170, width: 110, height: 12)])
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
        // A translucent sidebar interrupted by a matching horizontal band
        // still has a visible divider in the transparent end margins.
        c.setFillColor(gray: 0.3, alpha: 32.0 / 255)
        c.fill(CGRect(x: 0, y: 0, width: 1, height: 320))
        c.setFillColor(gray: 0.3, alpha: 36.0 / 255)
        c.fill(CGRect(x: 1, y: 0, width: 1, height: 320))
        c.fill(CGRect(x: 2, y: 95, width: 318, height: 16))
        checkContactMasks(in: try #require(c.makeImage()), faces: [face])
    }

    @Test func faintSeamDoesNotExtendNarrowAvatar() throws {
        // A weak vertical edge two pixels to the left of the avatar
        // varies with the pane's opacity. The intervening column is empty.
        let width = 320, height = 81
        let c = try gradientPane(width: width, height: height) { x, _ in
            52 + 5 * min(x, 11)
        }
        for y in 0..<height {
            let opacity = 80 + 2 * min(y, height - 1 - y, 16) + (y / 5) % 5
            c.setFillColor(gray: 0.3, alpha: CGFloat(opacity) / 255)
            c.fill(CGRect(x: 12, y: y, width: width - 24, height: 1))
        }
        let face = CGRect(x: 14, y: 13, width: 4, height: 40)
        c.setBlendMode(.normal)
        c.setFillColor(gray: 236.0 / 255, alpha: 180.0 / 255)
        c.fill(face)
        let name = CGRect(x: 22, y: 16, width: 68, height: 13)
        let preview = CGRect(x: 22, y: 39, width: 108, height: 11)
        let masks = PrivacyScan.chatRegions(try #require(c.makeImage()), lines: [name, preview])
        #expect(masks.count == 2)
        #expect(masks.contains { $0.contains(face) })
        #expect(masks.contains { $0.contains(name) })
        #expect(!masks.contains { $0.intersects(preview) })
    }

    private func gradientPane(width: Int, height: Int, gray: CGFloat = 0.3,
                              alpha: (Int, Int) -> Int) throws -> CGContext {
        let c = try #require(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        c.setBlendMode(.copy)
        // A uniform middle and up to 16 columns of tint on each side.
        for y in 0..<height {
            let v = min(y, height - 1 - y, 16)
            c.setFillColor(gray: gray, alpha: CGFloat(alpha(16, v)) / 255)
            c.fill(CGRect(x: 0, y: y, width: width, height: 1))
            for x in 0..<16 {
                c.setFillColor(gray: gray, alpha: CGFloat(alpha(x, v)) / 255)
                c.fill([CGRect(x: x, y: y, width: 1, height: 1),
                        CGRect(x: width - 1 - x, y: y, width: 1, height: 1)])
            }
        }
        return c
    }

    @Test func contactsOnAVerticalFade() throws {
        // The fade crosses the top of the first portrait. In the second
        // image, trimming just the ends of the divider joins it to the face.
        for narrow in [true, false] {
            let c = try gradientPane(width: narrow ? 320 : 344, height: narrow ? 186 : 96) { x, y in
                if narrow { return x < 12 ? 32 + 2 * x : 92 + 2 * y }
                return (x < 16 ? 38 + 5 * x : 128) + 5 * y
            }
            let face = narrow ? CGRect(x: 15, y: 12, width: 5, height: 37)
                              : CGRect(x: 17, y: 12, width: 44, height: 44)
            let name = CGRect(x: face.maxX + 10, y: 15, width: 68, height: 13)
            let preview = CGRect(x: name.minX, y: face.maxY - 14, width: 108, height: 11)
            c.setFillColor(gray: 0.8, alpha: 1)
            c.fill([face, name, preview])
            let masks = PrivacyScan.chatRegions(try #require(c.makeImage()), lines: [name, preview])
            #expect(masks.count == 2)
            #expect(masks.contains { $0.contains(face) })
            #expect(masks.contains { $0.contains(name) })
            #expect(!masks.contains { $0.intersects(preview) })
        }
    }

    @Test func twoLinesInOneBubbleAcrossAFade() throws {
        // Splitting the bubble horizontally makes its first line look like a sender.
        let c = try gradientPane(width: 260, height: 160) { x, y in x < 16 ? 32 + x : 64 + 5 * y }
        let face = CGRect(x: 17, y: 1, width: 6, height: 44)
        let bubble = CGRect(x: 33, y: 3, width: 126, height: 44)
        let text = [CGRect(x: 41, y: 6, width: 76, height: 9), CGRect(x: 41, y: 23, width: 96, height: 9)]
        c.setBlendMode(.normal)
        c.setFillColor(gray: 0.8, alpha: 192.0 / 255)
        c.fill([face, bubble])
        c.setFillColor(gray: 0.15, alpha: 1)
        c.fill(text)
        for lines in [[], text] {
            try checkPortraits(in: c, avatars: [face], reply: bubble, lines: lines)
        }
    }

    @Test func curvedPortraitBesideTranslucentBorder() throws {
        let c = try gradientPane(width: 480, height: 212, gray: 0.8) { x, _ in x < 4 ? 24 + 2 * x : 96 }
        let face = CGRect(x: 431, y: 24, width: 44, height: 44)
        let reply = CGRect(x: 291, y: 24, width: 126, height: 44)
        c.setFillColor(gray: 0.78, alpha: 1)
        c.addPath(CGPath(roundedRect: face, cornerWidth: 19, cornerHeight: 19, transform: nil))
        c.fillPath()
        c.fill(reply)
        try checkPortraits(in: c, avatars: [face], reply: reply)
    }

    @Test func nicknameAboveBubbleMeetingSecondBorder() throws {
        let c = try gradientPane(width: 240, height: 240) { x, _ in
            x == 0 ? 32 : (x == 1 ? 78 : 86 + min(2, x - 2) * 4)
        }
        let face = CGRect(x: 5, y: 8, width: 44, height: 44)
        let name = CGRect(x: 57, y: 10, width: 68, height: 12)
        let bubble = CGRect(x: 57, y: 33, width: 182, height: 44)
        let text = CGRect(x: 65, y: 48, width: 76, height: 14)
        c.setFillColor(gray: 0.8, alpha: 1)
        c.fill([face, name])
        c.addPath(CGPath(roundedRect: bubble, cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.fillPath()
        c.setFillColor(gray: 0.15, alpha: 1)
        c.fill(text)
        try checkPortraits(in: c, avatars: [face, name], reply: bubble, lines: [name, text])
    }

    private func checkContactMasks(in image: CGImage, faces: [CGRect]) {
        let names = faces.map { CGRect(x: $0.maxX + 14, y: $0.minY + 3, width: 84, height: 14) }
        let previews = faces.map { CGRect(x: $0.maxX + 14, y: $0.minY + 30, width: 110, height: 12) }
        let masks = PrivacyScan.chatRegions(image, lines: names + previews)
        #expect(masks.count == faces.count * 2)
        for box in faces + names {
            #expect(masks.contains { $0.contains(box) })
        }
        for box in previews {
            #expect(!masks.contains { $0.intersects(box) })
        }
    }

    @Test func faintOutlineOnDarkChatBackground() throws {
        let c = try #require(CGContext(data: nil, width: 480, height: 320, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func fill(_ box: CGRect, value: CGFloat) {
            let gray = value / 255
            c.setFillColor(red: gray, green: gray, blue: gray, alpha: 1)
            c.fill(box)
        }
        fill(CGRect(x: 0, y: 0, width: 480, height: 320), value: 32)
        fill(CGRect(x: 16, y: 180, width: 44, height: 44), value: 24)
        fill(CGRect(x: 32, y: 190, width: 10, height: 18), value: 210)
        fill(CGRect(x: 82, y: 116, width: 120, height: 108), value: 140)
        let image = try #require(c.makeImage())
        let regions = PrivacyScan.chatRegions(image, lines: [])
        #expect(regions.count == 1)
        #expect(regions.first?.contains(CGRect(x: 16, y: 96, width: 44, height: 44)) == true)
    }

    @Test(arguments: [true, false], [false, true])
    func shortMessageNextToAvatar(incoming: Bool, clipped: Bool) {
        let edge: CGFloat = clipped ? 0 : 16
        let avatar = CGRect(x: edge, y: 64, width: clipped ? 51 : 70, height: 70)
        func oriented(_ r: CGRect) -> CGRect {
            incoming ? r : CGRect(x: 900 - r.maxX, y: r.minY, width: r.width, height: r.height)
        }
        for size in [CGSize(width: 58, height: 64), CGSize(width: 70, height: 74),
                     CGSize(width: 80, height: 74), CGSize(width: 88, height: 74), CGSize(width: 150, height: 74)] {
            let bubble = CGRect(origin: CGPoint(x: avatar.maxX + 14, y: 70), size: size)
            let body = CGRect(x: bubble.midX - 14, y: 94, width: 28, height: 24)
            let time = CGRect(x: bubble.maxX + 8, y: bubble.maxY - 24, width: 56, height: 18)
            for lines in [[body, time], [time], [body]] {
                let layout = ChatLayout(width: 900, components: [avatar, bubble].map(oriented),
                                        lines: lines.map(oriented))
                #expect(layout.regions() == [oriented(avatar)], "size \(size), OCR \(lines)")
            }
        }
    }

    @Test(arguments: [true, false])
    func singleRowWithLetteredAvatar(incoming: Bool) {
        func oriented(_ r: CGRect) -> CGRect {
            incoming ? CGRect(x: 900 - r.maxX, y: r.minY, width: r.width, height: r.height) : r
        }
        let avatar = oriented(CGRect(x: 814, y: 16, width: 70, height: 70))
        let bubble = oriented(CGRect(x: 728, y: 22, width: 72, height: 74))
        let lines = [CGRect(x: 747, y: 45, width: 30, height: 22), CGRect(x: 834, y: 38, width: 30, height: 22)]
        // On a tight crop even the straight sides of both tiles can appear as dividers.
        let edges = [avatar.minX, avatar.maxX, bubble.minX, bubble.maxX].sorted()
        let layout = ChatLayout(width: 900, components: [avatar, bubble], lines: lines.map(oriented), dividers: edges)
        #expect(layout.regions() == [avatar])
    }

    @Test func singleGlyphReplyWithoutOCR() {
        let sender = CGRect(x: 360, y: 64, width: 70, height: 70)
        let reply = CGRect(x: 444, y: 70, width: 58, height: 64)
        let glyph = CGRect(x: 464, y: 92, width: 18, height: 19)
        let own = CGRect(x: 835, y: 184, width: 65, height: 70)
        let outgoing = CGRect(x: 748, y: 190, width: 73, height: 74)
        let dots = [768, 778, 788].map { CGRect(x: $0, y: 232, width: 5, height: 5) }
        let rows = [sender, reply, own, outgoing]
        let layout = ChatLayout(width: 900, components: rows + [glyph] + dots, lines: [], dividers: [332])
        #expect(layout.regions() == [sender, own])
        // Pairs of plain controls are insufficient evidence on their own.
        #expect(ChatLayout(width: 900, components: rows, lines: [], dividers: [332]).regions().isEmpty)
    }

    @Test(arguments: [28, 68])
    func repeatedShortBubblesDoNotFormAnAvatarColumn(margin: Int) {
        let avatars = [40, 160, 280].map { CGRect(x: 360, y: $0, width: 60, height: 60) }
        let initials = avatars.map { $0.insetBy(dx: 17, dy: 19) }
        let bubbles = avatars.map { CGRect(x: 434, y: $0.minY + 4, width: 70, height: 62) }
        let body = bubbles.map { CGRect(x: 452, y: $0.minY + 20, width: 30, height: 22) }
        let times = bubbles.map { CGRect(x: 516, y: $0.maxY - 20, width: 42, height: 16) }
        let masks = ChatLayout(width: 900, components: avatars + bubbles, lines: body + times + initials,
                               dividers: [360 - CGFloat(margin)]).regions()
        #expect(avatars.allSatisfy { masks.contains($0) })
        #expect(!masks.contains { mask in (bubbles + times).contains { mask.intersects($0) } })
    }

    @Test(arguments: [true, false])
    func stickerBesideNextRowText(incoming: Bool) {
        func mirror(_ r: CGRect) -> CGRect {
            incoming ? r : CGRect(x: 540 - r.maxX, y: r.minY, width: r.width, height: r.height)
        }
        let avatar = CGRect(x: 16, y: 40, width: 44, height: 44)
        let sticker = CGRect(x: 74, y: 40, width: 96, height: 96)
        let other = CGRect(x: 480, y: 156, width: 44, height: 44)
        let reply = CGRect(x: 219, y: 158, width: 247, height: 44)
        let body = CGRect(x: 231, y: 171, width: 223, height: 18)
        let masks = ChatLayout(width: 540, components: [avatar, sticker, other, reply].map(mirror),
                               lines: [mirror(body)]).regions()
        #expect(masks.count == 2 && masks.contains(mirror(avatar)) && masks.contains(mirror(other)))
    }

    @Test func croppedMessageAtTopIsNotAChatTitle() {
        let clipped = CGRect(x: 74, y: 0, width: 324, height: 38)
        let body = CGRect(x: 86, y: 8, width: 300, height: 18)
        let other = CGRect(x: 480, y: 156, width: 44, height: 44)
        let reply = CGRect(x: 219, y: 158, width: 247, height: 44)
        let masks = ChatLayout(width: 540, components: [clipped, other, reply], lines: [body]).regions()
        #expect(masks == [other])
        let wrapped = CGRect(x: 74, y: 0, width: 376, height: 62)
        let last = CGRect(x: 86, y: 32, width: 256, height: 18)
        let multi = ChatLayout(width: 540, components: [wrapped, other, reply], lines: [body, last])
        #expect(multi.regions() == [other])
        let heading = CGRect(x: 215, y: 8, width: 110, height: 18)
        let full = ChatLayout(width: 540, components: [other, reply], lines: [heading]).regions()
        #expect(full.contains(heading))
        let button = CGRect(x: 202, y: 2, width: 136, height: 32)
        let bordered = ChatLayout(width: 540, components: [button, other, reply], lines: [heading])
        #expect(bordered.regions().contains(heading))
        let cut = CGRect(x: 202, y: 0, width: 136, height: 32)
        let partial = ChatLayout(width: 540, components: [cut, other, reply], lines: [heading])
        #expect(partial.regions() == [other])
    }

    @Test(arguments: [true, false], [1, 2])
    func conversationListAtCropEdge(dark: Bool, scale: Int) throws {
        for inset in [0, 56] {
            try checkCroppedList(dark: dark, scale: scale, inset: inset)
        }
        try checkCroppedList(dark: dark, scale: scale, inset: 56, rounded: true)
        // A tight window crop can leave too little shadow to sample its full fade.
        for inset in [1, 4, 56] {
            for opacity: CGFloat in [1, 0.25] {
                try checkCroppedList(dark: dark, scale: scale, inset: inset, rounded: true,
                                     shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: opacity)
            }
        }
        for left in [-23, 12] {
            try checkCroppedList(dark: dark, scale: scale, inset: 56, left: left, badges: true)
        }
    }

    @Test(arguments: [false, true])
    func softShadowKeepsLastContactAndReplySeparate(interruptedFrame: Bool) throws {
        try checkCroppedList(dark: true, scale: 2, inset: 56, rounded: true,
                             shadow: (offset: 8, blur: 192, alpha: 0.2), opacity: 0.25,
                             interruptedFrame: interruptedFrame)
    }

    @Test func broadShadowBandDoesNotBecomeAContact() throws {
        try checkCroppedList(dark: true, scale: 2, inset: 56, rounded: true,
                             shadow: (offset: 8, blur: 192, alpha: 0.2), opacity: 0.25,
                             interruptedFrame: true, lowerShadow: (487.5, CGColor(gray: 1, alpha: 0.63)))
    }

    @Test(arguments: [1, 2])
    func brightShadowAboveTheFrameKeepsTheTopPortraitSeparate(scale: Int) throws {
        // A bright pixel in a rounded corner and a faint seam at the
        // sidebar divider can each interrupt the horizontal frame.
        try checkCroppedList(dark: false, scale: scale, inset: 56, rounded: true,
                             shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: 0.25,
                             lowerShadow: (-17, CGColor(gray: 1, alpha: 161.0 / 255)))
    }

    @Test func shadowStripeDoesNotJoinTheBottomCornerToTheLastContact() throws {
        // A change in the shadow just below the window and a two-pixel
        // detail in the rounded clip together connected the entire frame.
        try checkCroppedList(dark: true, scale: 2, inset: 56, rounded: true,
                             shadow: (offset: 8, blur: 192, alpha: 0.2), opacity: 0.25,
                             lowerShadow: (661, CGColor(gray: 1, alpha: 0.55)),
                             cornerDetail: CGRect(x: 0, y: 637, width: 2, height: 1))
    }

    @Test func faintColorBehindShadowKeepsTheLastRowSeparate() throws {
        for (dark, scale, opacity, gray) in [(false, 1, 1.0, 0.0), (true, 2, 0.25, 1.0), (false, 2, 0.25, 1.0)] {
            try checkCroppedList(dark: dark, scale: scale, inset: 56, rounded: true,
                                 shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: CGFloat(opacity),
                                 backing: (CGFloat(gray), 1.0 / 255, 520))
        }
    }

    @Test(arguments: [0.0, 1.0])
    func singleShadowColumnKeepsTheOutgoingPortraitSeparate(gray: CGFloat) throws {
        // After downscaling there is no second pixel to sample outside this frame.
        try checkCroppedList(dark: true, scale: 2, inset: 1, rounded: true,
                             shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: 0.25,
                             backing: (gray, 1.0 / 255, 520))
    }

    @Test(arguments: [1, 2])
    func wideMarginWithUniformBackingStillShowsTheWindowCorner(scale: Int) throws {
        // These backgrounds straddle the contrast threshold of a blended
        // edge between a translucent sidebar and the shadow.
        for (dark, alpha) in [(true, 16), (true, 27), (true, 32), (false, 54)] {
            try checkCroppedList(dark: dark, scale: scale, inset: 56, rounded: true,
                                 shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: 0.25,
                                 backing: (1, CGFloat(alpha) / 255, -56))
        }
    }

    @Test(arguments: [217, 235])
    func brightShadowCanStartOutsideTheWindowBorder(alpha: Int) throws {
        // On a strong gradient both sides can reach the contrast threshold
        // several pixels before the actual vertical borders.
        try checkCroppedList(dark: true, scale: 2, inset: 56, rounded: true,
                             shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: 0.25,
                             backing: (1, 32.0 / 255, -56),
                             lowerShadow: (12, CGColor(gray: 1, alpha: CGFloat(alpha) / 255)))
    }

    @Test func darkShadowCanDimTheColorBehindIt() throws {
        // The same dark shadow may also start partway down the window.
        let alpha: CGFloat = 216.0 / 255
        try checkCroppedList(dark: true, scale: 2, inset: 56, rounded: true,
                             shadow: (offset: -4, blur: 64, alpha: alpha), opacity: 0.25,
                             backing: (1, 32.0 / 255, -56))
        try checkCroppedList(dark: true, scale: 2, inset: 56, rounded: true,
                             shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: 0.25,
                             backing: (1, 32.0 / 255, -56),
                             lowerShadow: (279, CGColor(gray: 0, alpha: alpha)))
    }

    @Test func pairedMarginsRemainAfterBothCornersAreCropped() throws {
        for (inset, scale) in [(2, 1), (96, 2)] {
            try checkCroppedList(dark: true, scale: scale, inset: inset, rounded: true,
                                 shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: 0.25,
                                 backing: (1, 16.0 / 255, -CGFloat(inset)))
        }
    }

    @Test func shadowChangingColorPartwayDownTheFrame() throws {
        // Reconstruct the two observed transitions and a tinted edge.
        for (dark, inset, y, color) in [(true, 56, 359, CGColor(gray: 1, alpha: 161.0 / 255)),
                                        (false, 4, 510, CGColor(gray: 0.21, alpha: 0.25)),
                                        (true, 1, 520, CGColor(red: 0.1, green: 0.5, blue: 0.8, alpha: 0.26))] {
            try checkCroppedList(dark: dark, scale: 2, inset: inset, rounded: true,
                                 shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: 0.25,
                                 lowerShadow: (CGFloat(y), color))
        }
    }

    @Test(arguments: [false, true])
    func shadowTransitionAcrossTheMiddleRow(dark: Bool) throws {
        // A change partway through one scanline can look like an earlier
        // window boundary. Include the transition on either side of the view.
        for x in [CGFloat(-2.5), 1531.5] {
            try checkCroppedList(dark: dark, scale: 2, inset: 56, rounded: true,
                                 shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: 0.25,
                                 lowerShadow: (325, CGColor(gray: 0, alpha: 0.8)), transitionX: x)
        }
    }

    @Test func strongerShadowNearTheLastRow() throws {
        // Both vertical edges are continuous except at the corners.
        // Below the switch, even the shadow at the edge of the crop
        // can be darker than the shadow halfway down the side.
        let black = CGColor(gray: 0, alpha: 0.8)
        let red = try #require(CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [1, 0, 0, 0.8]))
        for (dark, y, color) in [(false, 513.5, black), (true, 527.5, black), (true, 560.5, red)] {
            try checkCroppedList(dark: dark, scale: 2, inset: 1, rounded: true,
                                 shadow: (offset: -4, blur: 64, alpha: 0.26), opacity: 0.25,
                                 lowerShadow: (CGFloat(y), color))
        }
    }

    @Test func roundedCornersAfterVerticalCropping() throws {
        // Keep the curved sides but lose both horizontal edges. In the
        // last row alone, only a short stretch of the broad shadow remains.
        try checkCroppedList(dark: true, scale: 1, inset: 56, rounded: true,
                             shadow: (offset: 8, blur: 192, alpha: 0.2), opacity: 0.25,
                             lowerShadow: (-56, CGColor(gray: 0.21, alpha: 0.2)),
                             trims: [(58, 58), (560, 42)])
    }

    private func checkCroppedList(dark: Bool, scale: Int, inset: Int, left: Int = -23,
                                  badges: Bool = false, rounded: Bool = false,
                                  shadow: (offset: CGFloat, blur: CGFloat, alpha: CGFloat)? = nil,
                                  opacity: CGFloat = 1, interruptedFrame: Bool = false,
                                  backing: (gray: CGFloat, alpha: CGFloat, y: CGFloat)? = nil,
                                  lowerShadow: (y: CGFloat, color: CGColor)? = nil,
                                  transitionX: CGFloat? = nil, cornerDetail: CGRect? = nil,
                                  trims: [(top: Int, bottom: Int)] = []) throws {
        // The contact pane and the chat share the screenshot. Only the right
        // portion of each contact avatar survives the crop.
        let factor = CGFloat(scale)
        let window = CGRect(x: 0, y: 0, width: 1529, height: 651)
        let c = try #require(CGContext(data: nil, width: (1529 + 2 * inset) * scale,
            height: (651 + 2 * inset) * scale, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: CGFloat(inset) * factor, y: (window.height + CGFloat(inset)) * factor)
        c.scaleBy(x: factor, y: -factor)
        let corner: CGFloat = rounded ? 22 : 0
        let outline = CGPath(roundedRect: window, cornerWidth: corner, cornerHeight: corner, transform: nil)
        let canvas = window.insetBy(dx: -CGFloat(inset), dy: -CGFloat(inset))
        // Other tests draw translucent shapes concurrently. Isolate each
        // translucent fill so its color stays constant throughout the raster.
        func inLayer(_ draw: () -> Void) {
            c.saveGState()
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            c.setBlendMode(.copy)
            draw()
            c.endTransparencyLayer()
            c.restoreGState()
        }
        if let backing {
            // With the same 1/255 alpha a white backing adds just one level
            // of premultiplied RGB to an otherwise black shadow.
            c.saveGState()
            c.setFillColor(gray: backing.gray, alpha: backing.alpha)
            c.fill(CGRect(x: canvas.minX, y: backing.y, width: canvas.width, height: canvas.maxY - backing.y))
            c.restoreGState()
        }
        if let shadow {
            func cast(_ color: CGColor, in clip: [CGRect] = []) {
                c.saveGState()
                if !clip.isEmpty { c.clip(to: clip) }
                inLayer {
                    c.setShadow(offset: CGSize(width: 0, height: shadow.offset), blur: shadow.blur, color: color)
                    c.addPath(outline)
                    c.fillPath()
                }
                c.restoreGState()
            }
            let black = CGColor(gray: 0, alpha: shadow.alpha)
            if let lowerShadow {
                let split = canvas.divided(atDistance: lowerShadow.y - canvas.minY, from: .minYEdge)
                if let transitionX {
                    let row = split.remainder.divided(atDistance: 1 / factor, from: .minYEdge)
                    let halves = row.slice.divided(atDistance: transitionX - canvas.minX, from: .minXEdge)
                    cast(black, in: [split.slice, halves.slice])
                    cast(lowerShadow.color, in: [halves.remainder, row.remainder])
                } else {
                    cast(black, in: [split.slice])
                    cast(lowerShadow.color, in: [split.remainder])
                }
            } else {
                cast(black)
            }
        }
        c.saveGState()
        c.addPath(outline)
        c.clip()
        func fill(_ r: CGRect, _ value: CGFloat, radius: CGFloat = 0) {
            c.setFillColor(gray: value, alpha: 1)
            c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.fillPath()
        }
        let ink: CGFloat = dark ? 0.92 : 0.08
        fill(window, dark ? 0.12 : 0.95)
        let sidebar = CGRect(x: 0, y: 0, width: 433, height: window.height)
        if opacity < 1 {
            // Clearing through a rounded clip while other tests draw shadows
            // can change their colors. Copy transparent pixels into the clip.
            c.saveGState()
            c.setBlendMode(.copy)
            c.setFillColor(CGColor.clear)
            c.fill(sidebar)
            c.restoreGState()
        }
        inLayer {
            c.setFillColor(gray: dark ? 0.21 : 0.87, alpha: opacity)
            c.fill(sidebar)
            if let cornerDetail {
                c.setFillColor(gray: 0, alpha: 216.0 / 255)
                c.fill(cornerDetail)
            }
        }
        let icons = [45, 175, 305, 435, 565].map { CGRect(x: left, y: $0, width: 72, height: 72) }
        let names = icons.map { CGRect(x: $0.maxX + 20, y: $0.minY + 6, width: 102, height: 24) }
        let previews = icons.map { CGRect(x: $0.maxX + 20, y: $0.minY + 48, width: 175, height: 20) }
        let times = icons.map { CGRect(x: 345, y: $0.minY + 7, width: 64, height: 20) }
        for icon in icons { fill(icon, ink, radius: 12) }
        if badges {
            // A wide unread count protrudes from the upper right of the portrait.
            for icon in [icons[0], icons[2], icons[3]] {
                fill(CGRect(x: icon.maxX - 19, y: icon.minY - 11, width: 38, height: 26), 0.5, radius: 13)
            }
        }
        for name in names {
            for i in 0..<4 { fill(CGRect(x: left + 92 + i * 26, y: Int(name.minY), width: 24, height: 24), ink) }
        }
        // Some timestamps align with the other side of the first chat column.
        let senders = [1, 2].map { CGRect(x: 455, y: icons[$0].minY, width: 70, height: 70) }
        let messages = senders.map { CGRect(x: 544, y: $0.minY + 5, width: 170, height: 72) }
        for row in senders + messages { fill(row, ink, radius: 10) }
        for time in times { fill(time, 0.52) }
        let outgoing = CGRect(x: 1464, y: 542, width: 70, height: 70)
        let reply = CGRect(x: 1362, y: 548, width: 88, height: 74)
        let word = CGRect(x: 1385, y: 573, width: 32, height: 22)
        let time = CGRect(x: 1293, y: 593, width: 60, height: 18)
        fill(outgoing, 0.84, radius: 9)
        fill(outgoing.insetBy(dx: 14, dy: 14), 0.4, radius: 8)
        fill(reply, 0.6, radius: 11)
        let first = CGRect(x: 1464, y: -15, width: 70, height: 70)
        let firstBubble = CGRect(x: 1281, y: -18, width: 160, height: 70)
        if rounded {
            fill(first, 0.84, radius: 9)
            fill(firstBubble, 0.6, radius: 11)
        }
        c.restoreGState()
        if interruptedFrame {
            // Small marks straddle the frame between contacts.
            for x in [window.minX, window.maxX] {
                fill(CGRect(x: x - 6, y: 268, width: 12, height: 4), 0.55)
            }
        }
        let image = try #require(c.makeImage())
        let pixels = CGAffineTransform(scaleX: factor, y: factor).translatedBy(x: CGFloat(inset), y: CGFloat(inset))
        var recognized = names.map { $0.insetBy(dx: badges ? -2 : 0, dy: 0) }
        recognized.remove(at: 2) // The glyph fallback must still cover this name.
        let lines = (recognized + previews + times + [word, time]).map { $0.applying(pixels) }
        let masks = PrivacyScan.chatRegions(image, lines: lines)
        let outgoingAvatars = rounded ? [outgoing, first] : [outgoing]
        let sample = "dark=\(dark) scale=\(scale) inset=\(inset) left=\(left) badges=\(badges) rounded=\(rounded) "
            + "shadow=\(String(describing: shadow)) opacity=\(opacity) interruptedFrame=\(interruptedFrame)"
            + " backing=\(String(describing: backing)) lowerShadow=\(String(describing: lowerShadow))"
            + " transitionX=\(String(describing: transitionX))"
        for box in icons + senders + names + outgoingAvatars {
            let visible = box.intersection(window)
            #expect(masks.contains { $0.contains(visible.insetBy(dx: 2, dy: 2).applying(pixels)) },
                    "missed identity at \(box.origin), \(sample)")
        }
        for box in messages + previews + times + [reply, time, firstBubble] {
            #expect(!masks.contains { $0.intersects(box.applying(pixels)) },
                    "unexpected mask at \(box.origin), \(sample)")
        }
        guard backing != nil || !trims.isEmpty else { return }
        // Cropping to the last row or the contacts pane can leave shadow
        // padding wider than a tenth of the remaining image.
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rows = [corner, 154, 474].map {
            full.divided(atDistance: (CGFloat(inset) + $0) * factor, from: .minYEdge).remainder
        }
        // A vertical crop may also remove both rounded ends, leaving
        // only the matching shadow margins to identify the window.
        let middle = full.insetBy(dx: 0, dy: (CGFloat(inset) + corner) * factor)
        let pane = full.divided(atDistance: 260 * factor, from: .minXEdge).slice
        let cuts = trims.map {
            CGRect(x: 0, y: $0.top * scale, width: image.width,
                   height: image.height - ($0.top + $0.bottom) * scale)
        }
        let crops = backing == nil ? [] : rows + [pane, middle]
        for crop in crops + cuts {
            let partial = try #require(image.cropping(to: crop))
            var text = lines.filter { crop.contains($0) }.map { $0.offsetBy(dx: 0, dy: -crop.minY) }
            if crop == pane && text.isEmpty {
                // One row of glyphs per icon without any OCR can also be a
                // grid of controls. Next, recognize the visible line fragments.
                #expect(PrivacyScan.chatRegions(partial, lines: []).isEmpty)
                text = lines.map { $0.intersection(crop) }.filter { !$0.isEmpty }
                #expect(!text.isEmpty)
            }
            let cropped = PrivacyScan.chatRegions(partial, lines: text).map { $0.offsetBy(dx: 0, dy: crop.minY) }
            let identities: [CGRect]
            if cuts.contains(crop) {
                identities = icons + names + senders + outgoingAvatars
            } else if crop == middle {
                identities = icons + names + senders + [outgoing]
            } else if crop == pane {
                identities = icons + names
            } else {
                identities = [icons[4], names[4], outgoing]
            }
            for box in identities {
                let retained = box.intersection(window).applying(pixels).intersection(crop)
                guard !retained.isEmpty else { continue }
                let visible = retained.insetBy(dx: 2 * factor, dy: 2 * factor)
                #expect(cropped.contains { $0.contains(visible) }, "\(crop) missed \(box.origin), \(sample)")
            }
            for content in messages + previews + times + [time, reply] {
                #expect(!cropped.contains { $0.intersects(content.applying(pixels)) }, "\(crop), \(sample)")
            }
        }
    }

    @Test func faintBubbleEdgeIsNotANicknameAndAdjustedAvatarsOnlyAppearOnce() {
        let first = CGRect(x: 16, y: 56, width: 70, height: 70)
        let second = CGRect(x: 16, y: 178, width: 72, height: 71)
        // At fractional downsampling a pale bubble may leave only a top edge.
        let top = CGRect(x: 114, y: 62, width: 171, height: 10)
        let body = CGRect(x: 132, y: 84, width: 110, height: 30)
        let masks = ChatLayout(width: 900, components: [first, second, top],
                               lines: [body, body.offsetBy(dx: 0, dy: 122)]).regions()
        #expect(!masks.contains { $0.intersects(top) || $0.intersects(body) })
        for avatar in [first, second] {
            #expect(masks.filter { $0.intersects(avatar) }.count == 1)
        }
    }

    @Test func missingTextOnOneListRowStillProtectsItsTitle() {
        let icons = [48, 178, 308].map { CGRect(x: 0, y: $0, width: 49, height: 72) }
        let label = CGRect(x: 68, y: 54, width: 77, height: 24)
        let preview = CGRect(x: 68, y: 95, width: 100, height: 22)
        let glyphs = [68, 96, 124].map { CGRect(x: $0, y: 184, width: 22, height: 24) }
        let summary = CGRect(x: 68, y: 225, width: 145, height: 22)
        let masks = ChatLayout(width: 920, components: icons + glyphs + [summary],
                               lines: [label, preview, label.offsetBy(dx: 0, dy: 260)], dividers: [420]).regions()
        #expect(icons.allSatisfy { masks.contains($0) })
        #expect(masks.contains { $0.contains(glyphs[0]) && $0.contains(glyphs[2]) })
        #expect(!masks.contains { $0.intersects(summary) })
    }

    @Test func listWithNoRecognizedTextNeedsTwoRowsOfGlyphs() {
        let icons = [90, 176, 262].map { CGRect(x: 100, y: $0, width: 48, height: 48) }
        var titles = [CGRect](), previews = [CGRect]()
        for icon in icons {
            for i in 0..<5 {
                titles.append(CGRect(x: 160 + CGFloat(i * 13), y: icon.minY + 3, width: 11, height: 16))
                previews.append(CGRect(x: 160 + CGFloat(i * 12), y: icon.minY + 31, width: 10, height: 13))
            }
        }
        func masks(_ items: [CGRect]) -> [CGRect] {
            ChatLayout(width: 1200, components: icons + items, lines: [], dividers: [84, 396]).regions()
        }
        let highlight = CGRect(x: 90, y: 164, width: 300, height: 72)
        for frames in [[], [highlight]] {
            let detected = masks(titles + previews + frames)
            #expect(detected.count == 6)
            #expect((icons + titles).allSatisfy { box in detected.contains { $0.contains(box) } })
            #expect(!previews.contains { row in detected.contains { $0.intersects(row) } })
        }
        #expect(masks(titles).isEmpty)
    }

    @Test func singleContactAfterNavigationRail() {
        let contact = CGRect(x: 130, y: 28, width: 48, height: 48)
        let name = CGRect(x: 198, y: 30, width: 82, height: 13)
        let preview = CGRect(x: 198, y: 59, width: 110, height: 13)
        func masks(_ lines: [CGRect]) -> [CGRect] {
            ChatLayout(width: 900, components: [contact], lines: lines, dividers: [112, 422]).regions()
        }
        let detected = masks([name, preview])
        #expect(detected.contains(contact) && detected.contains(name))
        #expect(!detected.contains { $0.intersects(preview) })
        #expect(masks([name]).isEmpty)
        #expect(masks([name, preview.offsetBy(dx: 28, dy: 0)]).isEmpty)
    }

    @Test func selectedContactInsideRoundedHighlight() {
        let contact = CGRect(x: 100, y: 176, width: 48, height: 48)
        let name = CGRect(x: 160, y: 179, width: 63, height: 16)
        let preview = CGRect(x: 160, y: 207, width: 132, height: 13)
        let highlight = CGRect(x: 90, y: 164, width: 300, height: 72)
        let masks = ChatLayout(width: 1200, components: [highlight, contact], lines: [name, preview],
                               dividers: [84, 396]).regions()
        #expect(masks.count == 2 && masks.contains(contact) && masks.contains(name))
        let photo = CGRect(x: 90, y: 112, width: 300, height: 232)
        #expect(ChatLayout(width: 1200, components: [photo, contact],
                           lines: [name, preview], dividers: [84, 396]).regions().isEmpty)
    }

    @Test(arguments: [false, true])
    func consecutiveFileCardsAreNotSelectedContacts(incoming: Bool) {
        // Received files can be close to the pane edge, with an icon larger than the sender.
        let side = incoming ? 36 : 48
        let avatars = [90, 176].map { CGRect(x: incoming ? 412 : 1134, y: $0, width: side, height: side) }
        let x: CGFloat = incoming ? 460 : 864
        var components = avatars, labels = [CGRect]()
        for avatar in avatars {
            let y = avatar.minY
            components.append(CGRect(x: x, y: y, width: 256, height: 72))
            components.append(CGRect(x: x + 10, y: y + 12, width: 48, height: 48))
            labels.append(CGRect(x: x + 72, y: y + 15, width: 96, height: 16))
            labels.append(CGRect(x: x + 72, y: y + 43, width: 130, height: 13))
        }
        let edges: [CGFloat] = [84, 396, x, x + 256]
        for dividers in [[84, 396], edges, (edges + [avatars[0].maxX - 1]).sorted()] {
            // In a shallow crop the card's edges can look like pane dividers.
            let masks = ChatLayout(width: 1200, components: components, lines: labels, dividers: dividers).regions()
            #expect(masks == avatars)
        }
    }

    @Test func croppedGroupBadgeDoesNotCreateASecondMask() {
        let tiles = [CGRect(x: 0, y: 178, width: 7, height: 21), CGRect(x: 10, y: 168, width: 31, height: 31),
                     CGRect(x: 0, y: 202, width: 7, height: 21), CGRect(x: 10, y: 202, width: 21, height: 21)]
        let contact = CGRect(x: 0, y: 90, width: 33, height: 49)
        let title = CGRect(x: 44, y: 179, width: 63, height: 16)
        let preview = CGRect(x: 44, y: 207, width: 132, height: 13)
        let masks = ChatLayout(width: 1084, components: [contact] + tiles,
                               lines: [title, preview, title.offsetBy(dx: 0, dy: -86)], dividers: [280]).regions()
        #expect(masks.filter { $0.contains(CGPoint(x: 24, y: 186)) }.count == 1)
        #expect(masks.count == 4 && masks.contains(title))
    }

    @Test(arguments: [true, false], [8, 15, 36])
    func fileCardAndSenderAtCropEdge(incoming: Bool, visible: Int) {
        let avatar = CGRect(x: incoming ? 0 : 280, y: 90, width: visible, height: 36)
        let card = CGRect(x: incoming ? visible + 12 : 12, y: 90, width: 256, height: 72)
        let icon = CGRect(x: card.minX + 10, y: 102, width: 48, height: 48)
        let name = CGRect(x: card.minX + 72, y: 105, width: 96, height: 16)
        let size = CGRect(x: card.minX + 72, y: 133, width: 130, height: 13)
        let masks = ChatLayout(width: incoming ? 900 : avatar.maxX, components: [avatar, card, icon],
                               lines: [name, size]).regions()
        #expect(masks == [avatar])
    }

    @Test func darkPaneFadingInwardIsNotAWindowShadow() throws {
        let c = try #require(CGContext(data: nil, width: 864, height: 384, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: 384)
        c.scaleBy(x: 1, y: -1)
        let pane = CGRect(x: 32, y: 32, width: 800, height: 320)
        c.addPath(CGPath(roundedRect: pane, cornerWidth: 12, cornerHeight: 12, transform: nil))
        c.clip()
        let colors = [CGColor(gray: 0, alpha: 0.4), CGColor(gray: 0, alpha: 0.12)]
        let gradient = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 1]))
        c.drawLinearGradient(gradient, start: CGPoint(x: 32, y: 32), end: CGPoint(x: 152, y: 32),
                             options: [.drawsAfterEndLocation])
        let avatar = CGRect(x: 48, y: 92, width: 44, height: 44)
        c.setFillColor(gray: 0.88, alpha: 1)
        c.addPath(CGPath(roundedRect: avatar, cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.fillPath()
        let name = CGRect(x: 106, y: 95, width: 84, height: 14)
        let preview = CGRect(x: 106, y: 122, width: 110, height: 12)
        let masks = PrivacyScan.chatRegions(try #require(c.makeImage()), lines: [name, preview])
        #expect(masks.contains { $0.contains(avatar.insetBy(dx: 1, dy: 1)) })
        #expect(masks.contains(name))
        #expect(!masks.contains { $0.intersects(preview) })
    }

    @Test(arguments: [false, true], [0.12, 0.25, 0.4, 0.6, 0.8, 0.95])
    func translucentPaneRetainsOpaqueAvatars(single: Bool, alpha: Double) throws {
        let avatars = (single ? [60] : [60, 160]).map { CGRect(x: 16, y: $0, width: 44, height: 44) }
        // On a translucent background, premultiplied RGB can match exactly.
        for gradient in [false, true] {
            try checkTranslucentPane(avatars: avatars, avatarGray: alpha < 0.5 ? 0.8 * alpha : 0.83) { c in
                let gray: CGFloat = alpha < 0.5 ? 0.8 : 0.2
                let colors = [CGColor(gray: gray, alpha: alpha),
                              CGColor(gray: gray, alpha: gradient ? min(1, alpha + 0.14) : alpha)]
                let fill = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 1]))
                c.drawLinearGradient(fill, start: .zero, end: CGPoint(x: 0, y: 320), options: [])
            }
        }
    }

    @Test func slowBlackPanelGradientKeepsContactAtMidHeight() throws {
        let avatars = [60, 160].map { CGRect(x: 16, y: $0, width: 44, height: 44) }
        try checkTranslucentPane(avatars: avatars, avatarGray: 0.32) { c in
            // The pane fades toward both ends, across the second avatar's top and bottom edges.
            for y in 0..<320 {
                let opacity = 64 + (min(y, 319 - y) + 3) / 4
                c.setFillColor(gray: 0, alpha: CGFloat(opacity) / 255)
                c.fill(CGRect(x: 0, y: y, width: 800, height: 1))
            }
        }
    }

    @Test(arguments: [5, 44], [0.0, 0.16, 1.0])
    func dividerKeepsTheFirstAvatarColumn(width: Int, titleBar: CGFloat) throws {
        // The last few pixels of a cropped avatar can be flush with a pane.
        for x in [1, 2, 16] {
            let avatars = [60, 160].map { CGRect(x: x, y: $0, width: width, height: 44) }
            try checkTranslucentPane(avatars: avatars, avatarGray: 0.32) { c in
                let colors = [36, 50, 36].map { CGColor(gray: 0.02, alpha: CGFloat($0) / 255) }
                let fill = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil))
                c.drawLinearGradient(fill, start: .zero, end: CGPoint(x: 120, y: 0), options: [.drawsAfterEndLocation])
                c.setFillColor(gray: 0.1, alpha: 0.4)
                c.fill(CGRect(x: x, y: 0, width: 300 - x, height: 320))
                if titleBar > 0 {
                    c.saveGState()
                    c.setBlendMode(.copy)
                    c.setFillColor(gray: 0.8, alpha: titleBar)
                    c.fill(CGRect(x: 0, y: 0, width: 800, height: 20))
                    c.restoreGState()
                }
            }
        }
    }

    @Test(arguments: [5, 44], [false, true])
    func translucentDividerKeepsContactsBetweenBars(width: Int, rounded: Bool) throws {
        // The divider at 80 is exactly one tenth of the image. Measured
        // padding can put the same divider just beyond that point.
        for x in [1, 2, 16, 80, 81] {
            let avatars = [60, 216].map { CGRect(x: x, y: $0, width: width, height: 44) }
            try checkTranslucentPane(avatars: avatars, avatarGray: 0.32, rounded: rounded, checkEmpty: !rounded) { c in
                if x > 1 {
                    let colors = [64, 78, 64].map { CGColor(red: 0.21, green: 0.30, blue: 0.78, alpha: CGFloat($0) / 255) }
                    let fill = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil))
                    c.drawLinearGradient(fill, start: .zero, end: CGPoint(x: 120, y: 0), options: [.drawsAfterEndLocation])
                }
                c.setFillColor(gray: 0.1, alpha: 0.34)
                c.fill(CGRect(x: x, y: 0, width: 300 - x, height: 320))
                if x > 2 {
                    c.setBlendMode(.copy)
                    c.setFillColor(gray: 0.8, alpha: 0.16)
                    c.fill([CGRect(x: 0, y: 0, width: 300, height: 36),
                            CGRect(x: 0, y: 284, width: 300, height: 36)])
                    c.setBlendMode(.normal)
                }
            }
        }
    }

    @Test(arguments: [1, 2, 16])
    func outgoingPortraitAtTranslucentDivider(inset: Int) throws {
        // The right contour reaches one pixel beyond the divider. A
        // translucent scroll thumb can occupy the same edge as a portrait.
        for thumb in [false, true] {
            let c = try #require(CGContext(data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.translateBy(x: 0, y: 240)
            c.scaleBy(x: 1, y: -1)
            let width = thumb ? 5 : 7
            let tile = CGRect(x: 400 - inset - width, y: 44, width: width, height: 44)
            let reply = CGRect(x: tile.minX - 122, y: 45, width: 110, height: 44)
            c.setFillColor(gray: 0.1, alpha: 0.34)
            c.fill(CGRect(x: 0, y: 0, width: 400 - inset, height: 240))
            c.setFillColor(gray: 0.8, alpha: 0.16)
            c.fill([CGRect(x: 0, y: 0, width: 400, height: 30), CGRect(x: 0, y: 210, width: 400, height: 30)])
            c.setFillColor(gray: 0.32, alpha: thumb ? 0.65 : 1)
            if thumb {
                c.addPath(CGPath(roundedRect: tile, cornerWidth: 2, cornerHeight: 2, transform: nil))
                c.fillPath()
            } else {
                c.fill(tile)
            }
            c.setFillColor(gray: 0.65, alpha: 1)
            c.fill(reply)
            try checkPortraits(in: c, avatars: thumb ? [] : [tile], reply: reply,
                               lines: [reply.insetBy(dx: 16, dy: 11)])
        }
    }

    @Test(arguments: [1, 16, 50, 51, 80], [false, true])
    func mixedPanesKeepOnlyTheOutgoingPortraitAtTheRightDivider(inset: Int, showThumb: Bool) throws {
        let c = try #require(CGContext(data: nil, width: 500, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: 240)
        c.scaleBy(x: 1, y: -1)
        // Sixteen matches the other side. Past one tenth of the width
        // a flat tinted margin no longer looks like window padding.
        let right = 500 - inset
        if inset > 50 {
            c.setFillColor(gray: 0.72, alpha: 0.25)
            c.fill(CGRect(x: 0, y: 0, width: 500, height: 240))
        }
        c.setFillColor(gray: 0.1, alpha: 0.34)
        c.fill(CGRect(x: 16, y: 0, width: 206, height: 240))
        c.setFillColor(gray: 0.55, alpha: 0.34)
        c.fill(CGRect(x: 222, y: 0, width: right - 222, height: 240))
        c.setFillColor(gray: 0.8, alpha: showThumb ? 1 : 0.16)
        c.fill([CGRect(x: 16, y: 0, width: right - 16, height: 30),
                CGRect(x: 16, y: 210, width: right - 16, height: 30)])
        c.setFillColor(gray: 0.8, alpha: 1)
        let contacts = [44, 152].map { CGRect(x: 16, y: $0, width: 5, height: 44) }
        let names = contacts.map { CGRect(x: 35, y: $0.minY + 3, width: 84, height: 14) }
        let previews = contacts.map { CGRect(x: 35, y: $0.minY + 30, width: 110, height: 12) }
        c.fill(contacts + names + previews)
        let replies = (showThumb ? [45, 153] : [45]).map { CGRect(x: right - 129, y: $0, width: 110, height: 44) }
        c.setFillColor(gray: 0.65, alpha: 1)
        c.fill(replies)
        let tile = CGRect(x: right - 7, y: 44, width: 7, height: 44)
        let thumb = tile.offsetBy(dx: 0, dy: 108)
        c.setFillColor(gray: 0.32, alpha: 1)
        c.fill(tile)
        if showThumb {
            c.setFillColor(gray: 0.32, alpha: 0.65)
            c.addPath(CGPath(roundedRect: thumb, cornerWidth: 2, cornerHeight: 2, transform: nil))
            c.fillPath()
        }
        let lines = names + previews + replies.map { $0.insetBy(dx: 16, dy: 11) }
        let masks = PrivacyScan.chatRegions(try #require(c.makeImage()), lines: lines)
        for target in contacts + names + [tile] { #expect(masks.contains { $0.contains(target) }) }
        for body in previews + replies + [thumb] { #expect(!masks.contains { $0.intersects(body) }) }
    }

    @Test(arguments: [false, true])
    func translucentContactAtTheCropIsNotATitleBar(top: Bool) throws {
        let c = try #require(CGContext(data: nil, width: 500, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: 240)
        c.scaleBy(x: 1, y: -1)
        c.setFillColor(gray: 0.1, alpha: 0.34)
        c.fill(CGRect(x: 16, y: 0, width: 232, height: 240))
        c.setFillColor(gray: 0.55, alpha: 0.34)
        c.fill(CGRect(x: 248, y: 0, width: 251, height: 240))
        let contacts = [0, 196].map { CGRect(x: 16, y: $0, width: 5, height: 44) }
        for contact in contacts {
            c.setFillColor(gray: 0.32, alpha: (contact.minY == 0) == top ? 0.65 : 1)
            c.fill(contact)
        }
        let names = contacts.map { CGRect(x: 35, y: $0.minY + 3, width: 84, height: 14) }
        let previews = contacts.map { CGRect(x: 35, y: $0.minY + 30, width: 100, height: 12) }
        c.setFillColor(gray: 0.9, alpha: 1)
        c.fill(names + previews)
        let masks = PrivacyScan.chatRegions(try #require(c.makeImage()), lines: names + previews)
        for target in contacts + names { #expect(masks.contains { $0.contains(target) }) }
        for body in previews { #expect(!masks.contains { $0.intersects(body) }) }
    }

    @Test(arguments: [5, 44])
    func repeatedContactsAtAShadowOrTintedMargin(width: Int) throws {
        // Matching fades look like a window frame. A wide flat margin can
        // also leave too little uninterrupted edge between the two rows.
        for (inset, shadow, offset) in [(2, true, 46), (16, true, 46), (56, true, 46),
                                        (56, false, 46), (16, false, 0)] {
            let c = try #require(CGContext(data: nil, width: 500, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.translateBy(x: 0, y: 240)
            c.scaleBy(x: 1, y: -1)
            if shadow {
                for x in 0..<500 {
                    let depth = min(x, 499 - x, inset)
                    c.setFillColor(gray: 0.3, alpha: CGFloat(32 + min(90, depth * 2)) / 255)
                    c.fill(CGRect(x: x, y: 0, width: 1, height: 240))
                }
            } else if offset > 0 {
                c.setFillColor(gray: 0.7, alpha: 0.25)
                c.fill(CGRect(x: 0, y: 0, width: 500, height: 240))
            }
            c.setFillColor(gray: 0.1, alpha: 0.34)
            c.fill(CGRect(x: inset, y: 0, width: 248 - inset, height: 240))
            c.setFillColor(gray: 0.55, alpha: 0.34)
            c.fill(CGRect(x: 248, y: 0, width: 252 - inset, height: 240))
            if offset > 0 {
                c.setFillColor(gray: 0.8, alpha: 0.16)
                c.fill([0, 210].map { CGRect(x: inset, y: $0, width: 500 - 2 * inset, height: 30) })
            }
            let contacts = [offset, 196 - offset].map { CGRect(x: inset, y: $0, width: width, height: 44) }
            let names = contacts.map { CGRect(x: $0.maxX + 14, y: $0.minY + 3, width: 84, height: 14) }
            let previews = contacts.map { CGRect(x: $0.maxX + 14, y: $0.minY + 30, width: 100, height: 12) }
            c.setFillColor(gray: 0.9, alpha: 1)
            c.fill(names + previews)
            let empty = try #require(c.makeImage())
            #expect(PrivacyScan.chatRegions(empty, lines: names + previews).isEmpty)
            let checkThumbs = width == 5 && inset == 16 && shadow
            if checkThumbs {
                c.setFillColor(gray: 0.32, alpha: 0.65)
                for tile in contacts {
                    c.addPath(CGPath(roundedRect: tile, cornerWidth: 2, cornerHeight: 2, transform: nil))
                    c.fillPath()
                }
                let thumbs = try #require(c.makeImage())
                #expect(PrivacyScan.chatRegions(thumbs, lines: names + previews).isEmpty)
            }
            c.setFillColor(gray: 0.32, alpha: offset == 0 ? 0.65 : 1)
            c.fill(contacts)
            let image = try #require(c.makeImage())
            if checkThumbs {
                // Repeating the first preview is not evidence for the second contact.
                let duplicate = names + [previews[0], previews[0]]
                #expect(PrivacyScan.chatRegions(image, lines: duplicate).isEmpty)
            }
            let masks = PrivacyScan.chatRegions(image, lines: names + previews)
            for item in contacts + names { #expect(masks.contains { $0.contains(item) }) }
            for preview in previews { #expect(!masks.contains { $0.intersects(preview) }) }
        }
    }

    @Test func faintMarksDoNotTurnAPaneDividerIntoContacts() throws {
        let avatars = [60, 216].map { CGRect(x: 16, y: $0, width: 5, height: 44) }
        try checkTranslucentPane(avatars: avatars, avatarGray: 0.32, checkEmpty: true) { c in
            c.setFillColor(gray: 0.1, alpha: 0.10)
            c.fill(CGRect(x: 16, y: 0, width: 284, height: 320))
            c.setFillColor(gray: 0.32, alpha: 0.05)
            c.fill(avatars)
        }
    }

    @Test func shortGradientDoesNotExtendTheMarginOfANarrowPane() throws {
        let avatars = [200, 350].map { CGRect(x: 36, y: $0, width: 5, height: 41) }
        try checkTranslucentPane(avatars: avatars, avatarGray: 0.32, width: 320, height: 900) { c in
            c.saveGState()
            c.clip(to: CGRect(x: 0, y: 36, width: 320, height: 828))
            let colors = [36, 52].map { CGColor(gray: 0.02, alpha: CGFloat($0) / 255) }
            let fill = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil))
            c.drawLinearGradient(fill, start: CGPoint(x: 20, y: 0), end: CGPoint(x: 36, y: 0),
                                 options: [.drawsBeforeStartLocation])
            c.setFillColor(gray: 0.1, alpha: 0.4)
            c.fill(CGRect(x: 36, y: 0, width: 264, height: 900))
            c.restoreGState()
        }
    }

    @Test func roundedContactsNearCornersAreNotWindowShadows() throws {
        let avatars = [1, 274].map { CGRect(x: 1, y: $0, width: 44, height: 44) }
        try checkTranslucentPane(avatars: avatars, avatarGray: 0.32, rounded: true) { c in
            let colors = [0.23, 0.28, 0.23].map { CGColor(gray: 0, alpha: $0) }
            let fill = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil))
            c.drawLinearGradient(fill, start: .zero, end: CGPoint(x: 0, y: 320), options: [])
        }
    }

    private func checkTranslucentPane(avatars: [CGRect], avatarGray: CGFloat, rounded: Bool = false,
                                      width: Int = 800, height: Int = 320, checkEmpty: Bool = false,
                                      drawBackground: (CGContext) throws -> Void) throws {
        let c = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        try drawBackground(c)
        if avatars.count > 1 {
            c.setFillColor(gray: 0.93, alpha: 1)
            c.fill(CGRect(x: 300, y: 0, width: width - 300, height: height))
        }
        let names = avatars.map { CGRect(x: $0.maxX + 14, y: $0.minY + 3, width: 84, height: 14) }
        let previews = avatars.map { CGRect(x: $0.maxX + 14, y: $0.minY + 30, width: 110, height: 12) }
        if checkEmpty {
            let empty = try #require(c.makeImage())
            #expect(PrivacyScan.chatRegions(empty, lines: names + previews).isEmpty)
        }
        c.setFillColor(gray: avatarGray, alpha: 1)
        if rounded {
            for avatar in avatars {
                c.addPath(CGPath(roundedRect: avatar, cornerWidth: 9, cornerHeight: 9, transform: nil))
                c.fillPath()
            }
        } else {
            c.fill(avatars)
        }
        let regions = PrivacyScan.chatRegions(try #require(c.makeImage()), lines: names + previews)
        #expect(regions.count == avatars.count * 2)
        #expect((avatars + names).allSatisfy { box in regions.contains { $0.contains(box) } })
        #expect(!previews.contains { text in regions.contains { $0.intersects(text) } })
    }

    @Test func twoMessagesDoNotFormAClippedGroupPortrait() {
        let avatars = [312, 424].map { CGRect(x: 466, y: $0, width: 70, height: 70) }
        let bubbles = [318, 430].map { CGRect(x: 564, y: $0, width: 180, height: 74) }
        let text = [338, 450].map { CGRect(x: 586, y: $0, width: 110, height: 32) }
        let masks = ChatLayout(width: 1529, components: avatars + bubbles, lines: text, dividers: [433]).regions()
        #expect(masks == avatars)
    }

    @Test(arguments: [false, true])
    func iconAndTextGridsDoNotFormGroupPortraits(text: Bool) {
        let size = text ? CGSize(width: 16, height: 18) : CGSize(width: 24, height: 24)
        let dx = text ? 20 : 32, dy = text ? 23 : 32
        var items = [CGRect](), lines = [CGRect]()
        for y in stride(from: 4, to: 300, by: dy) {
            for x in stride(from: 4, to: 380, by: dx) {
                items.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            }
            if text { lines.append(CGRect(x: 4, y: y, width: 380, height: 18)) }
        }
        #expect(ChatLayout(width: 900, components: items, lines: lines).regions().isEmpty)
    }

    @Test(arguments: [2, 3])
    func groupPortraitWithoutBackingPlate(grid: Int) {
        let rows = [90, 176, 262]
        let icons = rows.map { CGRect(x: 100, y: $0, width: 48, height: 48) }
        let titles = rows.map { CGRect(x: 160, y: $0 + 3, width: 63, height: 16) }
        let previews = rows.map { CGRect(x: 160, y: $0 + 31, width: 132, height: 13) }
        let step = 48 / grid
        var tiles = [CGRect]()
        for i in 0..<grid {
            for j in 0..<grid {
                tiles.append(CGRect(x: 102 + i * step, y: 178 + j * step, width: step - 4, height: step - 4))
            }
        }
        var badged = tiles
        let corner = (grid - 1) * grid
        badged[corner] = tiles[corner].union(CGRect(x: 140, y: 168, width: 16, height: 16))
        for group in [tiles, badged] {
            for edge: CGFloat in [84, 116] {
                let bounds = CGRect(x: edge, y: 0, width: 1000, height: 500)
                let items = ([icons[0], icons[2]] + group).map { $0.intersection(bounds) }.filter { !$0.isEmpty }
                let masks = ChatLayout(width: 1200, components: items, lines: titles + previews,
                                       dividers: [edge, 396]).regions()
                #expect(masks.count == 6)
                #expect((icons + titles).allSatisfy { masks.contains($0.intersection(bounds)) })
                #expect(!previews.contains { row in masks.contains { $0.intersects(row) } })
            }
            #expect(ChatLayout(width: 1200, components: group, lines: [], dividers: [84, 396]).regions().isEmpty)
        }
    }

    @Test func sliversOfCroppedContactsNeedAlignedNamesAndPreviews() {
        let portraits = [56, 186, 316].map { CGRect(x: 0, y: $0, width: 12, height: 72) }
        let names = portraits.map { CGRect(x: 32, y: $0.minY + 4, width: 98, height: 24) }
        let previews = portraits.map { CGRect(x: 32, y: $0.minY + 47, width: 150, height: 20) }
        func masks(_ lines: [CGRect]) -> [CGRect] {
            ChatLayout(width: 900, components: portraits, lines: lines, dividers: [365]).regions()
        }
        let detected = masks(names + previews)
        #expect((portraits + names).allSatisfy { detected.contains($0) })
        #expect(!previews.contains { row in detected.contains { $0.intersects(row) } })
        #expect(masks(names).isEmpty)
    }

    @Test func topContactDoesNotAlsoBecomeAChatHeader() {
        let contact = CGRect(x: 0, y: 45, width: 22, height: 72)
        let name = CGRect(x: 42, y: 51, width: 100, height: 25)
        let preview = CGRect(x: 42, y: 92, width: 180, height: 21)
        let avatar = CGRect(x: 466, y: 84, width: 70, height: 70)
        let message = CGRect(x: 564, y: 90, width: 180, height: 74)
        let regions = ChatLayout(width: 1500, components: [contact, avatar, message],
                                 lines: [name, preview], dividers: [433]).regions()
        #expect(regions.filter { $0.intersects(name) }.count == 1)
    }

    @Test func oneCroppedContactAndPaleMessage() throws {
        let c = try #require(CGContext(data: nil, width: 1529, height: 134, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: 134)
        c.scaleBy(x: 1, y: -1)
        c.setFillColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 1529, height: 134))
        c.setFillColor(gray: 0.84, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 433, height: 134))
        let contact = CGRect(x: -23, y: 28, width: 72, height: 72)
        let sender = CGRect(x: 466, y: 28, width: 70, height: 70)
        let bubble = CGRect(x: 564, y: 34, width: 180, height: 74)
        for box in [contact, sender, bubble] {
            c.setFillColor(gray: box == bubble ? 1 : 0.3, alpha: 1)
            c.addPath(CGPath(roundedRect: box, cornerWidth: 11, cornerHeight: 11, transform: nil))
            c.fillPath()
        }
        let title = CGRect(x: 68, y: 32, width: 108, height: 29)
        let preview = CGRect(x: 66, y: 74, width: 91, height: 22)
        let body = CGRect(x: 586, y: 56, width: 109, height: 29)
        let masks = PrivacyScan.chatRegions(try #require(c.makeImage()), lines: [title, preview, body])
        #expect(masks.contains { $0.contains(CGPoint(x: 24, y: 64)) })
        #expect(masks.contains(title))
        #expect(masks.contains { $0.contains(sender) })
        #expect(!masks.contains { $0.intersects(preview) || $0.intersects(bubble) })
    }

    @Test func mergedContactNameAndTimeRequireSmallerClockDigits() throws {
        let c = try #require(CGContext(data: nil, width: 900, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: 320)
        c.scaleBy(x: 1, y: -1)
        c.setFillColor(gray: 0.18, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 900, height: 320))
        c.setFillColor(gray: 0.88, alpha: 1)
        var lines = [CGRect](), suffixes = [CGRect]()
        for y: CGFloat in [42, 172, 248] {
            c.fill(CGRect(x: 12, y: y, width: 72, height: 72))
            c.fill(CGRect(x: 104, y: y + 6, width: 148, height: 25))
            // A stroke at the top right of the last character is not a badge.
            c.fill(CGRect(x: 258, y: y + 6, width: 20, height: 25))
            c.fill(CGRect(x: 274, y: y + 3, width: 11, height: 7))
            let day = y == 248
            let height: CGFloat = day ? 19 : (y == 42 ? 14 : 25)
            let width: CGFloat = day ? 150 : 45
            c.fill(CGRect(x: 294, y: y + 18 - height / 2, width: width, height: height))
            // OCR reports one line and an approximate subrange for a trailing time.
            lines.append(CGRect(x: 103, y: y + 3, width: width + 193, height: 30))
            suffixes.append(CGRect(x: 291, y: y + 3, width: width + 5, height: 30))
        }
        let masks = PrivacyScan.chatRegions(try #require(c.makeImage()), lines: lines, times: suffixes)
        #expect(masks.contains { $0.contains(CGPoint(x: 284, y: 60)) })
        #expect(!masks.contains { $0.intersects(CGRect(x: 294, y: 53, width: 45, height: 14)) })
        // A time-shaped suffix in the same font can be part of the nickname.
        #expect(masks.contains { $0.contains(CGPoint(x: 336, y: 190)) })
        // A weekday or relative date can have descenders below the clock digits.
        #expect(masks.contains { $0.contains(CGPoint(x: 284, y: 266)) })
        #expect(!masks.contains { $0.intersects(CGRect(x: 294, y: 257, width: 150, height: 19)) })
    }

    @Test(arguments: [(1, false), (2, true)])
    func readReceiptBesideABubbleWithoutAnAvatar(scale: Int, dark: Bool) throws {
        let factor = CGFloat(scale)
        let pixels = CGAffineTransform(scaleX: factor, y: factor)
        let status = dark ? "已读" : "Read"
        let ink: CGFloat = dark ? 0.93 : 0.07
        let contact = CGRect(x: 18, y: 28, width: 66, height: 66)
        let name = CGRect(x: 101, y: 30, width: 60, height: 21)
        let preview = CGRect(x: 101, y: 72, width: 108, height: 18)
        let sender = CGRect(x: 356, y: 76, width: 70, height: 70)
        let title = CGRect(x: 705, y: 20, width: 70, height: 26)
        let incoming = CGRect(x: 465, y: 104, width: 68, height: 23)
        let email = CGRect(x: 465, y: 165, width: 176, height: 23)
        enum Detail: String {
            case read, time, expandedOCR, missedBody, blankBody, missedStatus, otherStatus, stripes, dot, ribbon
            case nickname, missedName, clockAbove, face, badge, fineBorder, labelBubble, edgeBlocks, tab
        }
        let scenes: [[Detail]] = [
            [.read], [.time],
            [.read, .expandedOCR, .missedBody, .blankBody, .missedStatus, .otherStatus, .stripes, .dot, .edgeBlocks],
            [.read, .ribbon, .nickname, .missedName, .clockAbove, .face, .badge, .fineBorder, .labelBubble, .tab]
        ]
        for rows in scenes {
            let height = 196 + 117 * rows.count
            let c = try #require(CGContext(data: nil, width: 1140 * scale, height: height * scale,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.translateBy(x: 0, y: CGFloat(c.height))
            c.scaleBy(x: factor, y: -factor)
            var fragments = [SensitiveTextBounds.Fragment]()
            func fill(_ box: CGRect, _ gray: CGFloat, radius: CGFloat = 0) {
                c.setFillColor(gray: gray, alpha: 1)
                c.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
                c.fillPath()
            }
            func text(_ value: String?, _ box: CGRect, _ gray: CGFloat, count: Int = 4, pad: CGFloat = 0) {
                let step = box.width / CGFloat(count)
                for i in 0..<count {
                    fill(CGRect(x: box.minX + CGFloat(i) * step + 1, y: box.minY,
                                width: step - 3, height: box.height), gray)
                }
                if let value {
                    let frame = box.insetBy(dx: -pad, dy: -pad).applying(pixels)
                    fragments.append(.init(text: value, frame: frame) { _ in frame })
                }
            }
            fill(CGRect(x: 0, y: 0, width: 1140, height: height), dark ? 0.12 : 0.95)
            fill(CGRect(x: 0, y: 0, width: 340, height: height), dark ? 0.18 : 0.85)
            fill(contact, 0.66, radius: 10)
            fill(sender, ink, radius: 10)
            fill(CGRect(x: 445, y: 81, width: 305, height: 72), ink, radius: 10)
            // The exact receipt word can also be a contact, a name or a message.
            for label in [name, preview, title] { text(status, label, ink) }
            text(status, incoming, 1 - ink)
            text("demo@example.org", email, ink)

            var masked = [contact, name, sender, title, email], clear = [preview, incoming]
            var faces = [CGRect]()
            for (row, detail) in rows.enumerated() {
                let box = CGRect(x: 1036, y: 200 + row * 117, width: 88, height: 74)
                let body = CGRect(x: 1059, y: box.minY + 25, width: 32, height: 22)
                let mark = CGRect(x: 979, y: box.minY + 45, width: 48, height: 18)
                fill(box, 0.6, radius: 11)
                if detail == .edgeBlocks {
                    // Rotationally symmetric accents touch the outline and merge with it.
                    // Extending them into the corners keeps the visible fill convex.
                    let depth: CGFloat = dark ? 22 : 8
                    fill(CGRect(x: box.minX, y: box.minY + 22 - depth, width: 20, height: depth), 0.3)
                    fill(CGRect(x: box.maxX - 20, y: box.maxY - 22, width: 20, height: depth), 0.3)
                }
                if detail == .tab {
                    fill(CGRect(x: box.minX + 55, y: box.minY - 3, width: 20, height: 3), 0.3)
                }
                // These details are too thin to survive the contour filter.
                if detail == .stripes || detail == .ribbon {
                    let inset = detail == .stripes ? box.insetBy(dx: 14, dy: 3) : box.insetBy(dx: 0, dy: 21)
                    let stripe = CGRect(x: inset.minX, y: inset.minY, width: inset.width, height: 1 / factor)
                    fill(stripe, 0.92)
                    fill(stripe.offsetBy(dx: 0, dy: inset.height - stripe.height), 0.92)
                }
                if detail == .dot {
                    let size = 2 / factor
                    let dot = CGRect(x: box.maxX - size - 16, y: box.minY + 16, width: size, height: size)
                    fill(dot, 0.92, radius: size / 2)
                }
                if detail == .fineBorder {
                    // A one-pixel frame can disappear when contours are downsampled.
                    let inset = 1 / factor
                    fill(box.insetBy(dx: inset, dy: inset), 0.3, radius: 11 - inset)
                }
                if detail == .badge { fill(CGRect(x: 1113, y: box.minY + 1, width: 8, height: 8), 0.83, radius: 4) }
                if detail == .labelBubble { fill(mark.insetBy(dx: -1, dy: -1), 0.75, radius: 5) }
                if detail == .face { faces.append(body.applying(pixels)) }
                let value = detail == .time ? "10:11" : status
                let label = detail == .otherStatus ? "read" : value
                let pad: CGFloat = [.expandedOCR, .labelBubble].contains(detail) ? 1 : 0
                let word = detail == .blankBody ? " " : "OK"
                text(detail == .missedBody ? nil : word, body, 1 - ink, count: 2)
                text(detail == .missedStatus ? nil : label, mark, 0.52, pad: pad)
                if [.nickname, .missedName, .clockAbove].contains(detail) {
                    let upper = mark.offsetBy(dx: 0, dy: -42)
                    let nickname = detail == .clockAbove ? "10:11" : status
                    text(detail == .missedName ? nil : nickname, upper, ink)
                    if detail != .clockAbove { masked.append(upper) }
                }
                if [.read, .time, .expandedOCR].contains(detail) {
                    clear += [box, mark]
                } else {
                    masked.append(box)
                }
            }
            let times = fragments.filter { PrivacyScan.chatTimeSuffix($0.text) != nil }.map(\.frame)
            let image = try #require(c.makeImage())
            let regions = try PrivacyScan.regions(in: image, fragments: fragments, times: times,
                                                  facesAndCodes: faces, reread: { [] })
            let points = CGAffineTransform(scaleX: 1140, y: CGFloat(height))
            let masks = regions.map { $0.applying(points) }
            let scene = rows.map(\.rawValue).joined(separator: ", ")
            for target in masked { #expect(masks.contains { $0.contains(target) }, "\(scene) \(target)") }
            for target in clear { #expect(!masks.contains { $0.intersects(target) }, "\(scene) \(target)") }
        }
    }

    @Test func timeDoesNotTurnAnIsolatedReplyIntoAnAvatar() {
        for value in ["01:17", "9：08", "Yesterday 20:17", "下午 1:07", "9:30 PM", "•10:35"] {
            #expect(PrivacyScan.chatTimeSuffix(value) == value.startIndex..<value.endIndex)
        }
        for value in ["ok", "12:67", "Example09:20", "1:02 notes"] {
            #expect(PrivacyScan.chatTimeSuffix(value) == nil)
        }
        for merged in ["Example 09:20", "示例小组09:20"] {
            #expect(PrivacyScan.chatTimeSuffix(merged) == merged.range(of: "09:20"))
        }
        for merged in ["Example…Yesterday 09:20", "Example...Yesterday 09:20"] {
            #expect(PrivacyScan.chatTimeSuffix(merged) == merged.range(of: "Yesterday 09:20"))
        }
        let reply = CGRect(x: 734, y: 88, width: 82, height: 74)
        let time = CGRect(x: 668, y: 142, width: 54, height: 18)
        let word = CGRect(x: 759, y: 112, width: 32, height: 24)
        let cropped = ChatLayout(width: 900, components: [reply], lines: [word, time], times: [time])
        #expect(cropped.regions().isEmpty)
        let avatar = CGRect(x: 830, y: 80, width: 70, height: 70)
        let noBodyOCR = ChatLayout(width: 900, components: [reply, avatar], lines: [time], times: [time])
        #expect(noBodyOCR.regions() == [avatar])
    }

    @Test func clippedAvatarNeedsAnAdjacentMessage() {
        let left = CGRect(x: 0, y: 40, width: 20, height: 40)
        let right = CGRect(x: 510, y: 168, width: 30, height: 40)
        let tiles = [CGRect(x: 34, y: 40, width: 80, height: 80),
                     CGRect(x: 396, y: 168, width: 100, height: 70)]
        let masks = ChatLayout(width: 540, components: [left, right] + tiles, lines: []).regions()
        #expect(masks.contains(left))
        #expect(masks.contains(right))
        #expect(masks.count == 2)
        let time = CGRect(x: 28, y: 2, width: 34, height: 12)
        let cropped = ChatLayout(width: 540, components: [right, tiles[1]], lines: [time])
        #expect(cropped.regions() == [right])
        let text = CGRect(x: 34, y: 44, width: 120, height: 12)
        #expect(ChatLayout(width: 540, components: [left], lines: [text]).regions().isEmpty)
        let narrow = left.offsetBy(dx: 120, dy: 0)
        let media = tiles[0].offsetBy(dx: 120, dy: 0)
        #expect(ChatLayout(width: 540, components: [narrow, media], lines: []).regions().isEmpty)
    }

    @Test func ordinarySidebarIsNotAProfile() {
        let logo = CGRect(x: 14, y: 20, width: 48, height: 48)
        let icons = [112, 176, 242].map { CGRect(x: 25, y: $0, width: 26, height: 26) }
        let tiles = [CGRect(x: 80, y: 90, width: 48, height: 48),
                     CGRect(x: 132, y: 90, width: 48, height: 48)]
        let layout = ChatLayout(width: 800, components: [logo] + icons + tiles, lines: [])
        #expect(layout.regions().isEmpty)

        let action = CGRect(x: 360, y: 85, width: 28, height: 28)
        let label = CGRect(x: 398, y: 90, width: 110, height: 16)
        let pane = ChatLayout(width: 800, components: [action], lines: [label], dividers: [340])
        #expect(pane.regions().isEmpty)
    }

    @MainActor @Test func shadowDoesNotRevealDetailInsideAnAvatarTile() throws {
        let c = try #require(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8,
            bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in 0..<16 {
            c.setFillColor(gray: x.isMultiple(of: 2) ? 0 : 1, alpha: x < 12 ? 1 : 0.15)
            c.fill(CGRect(x: x, y: 0, width: 1, height: 16))
        }
        let base = try #require(c.makeImage())
        let mask = Annotation.privacyMask([CGRect(x: 0, y: 0, width: 1, height: 1)], blockSize: 16)
        let result = try #require(AnnotationRenderer.flattened(base: base, annotations: [mask],
            referencePointSize: CGSize(width: 16, height: 16)))
        let data = try #require(result.dataProvider?.data) as Data
        let firstPixel = data.prefix(4)
        #expect(firstPixel.contains { $0 > 0 })
        let uniform = stride(from: 4, to: 64, by: 4).allSatisfy { data[$0..<$0 + 4] == firstPixel }
        #expect(uniform)
    }
}
