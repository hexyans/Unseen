import AppKit
import Testing
@testable import Unseen

struct ChatAvatarTests {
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

    @Test func repeatedShortBubblesDoNotFormAnAvatarColumn() {
        let avatars = [40, 160, 280].map { CGRect(x: 360, y: $0, width: 60, height: 60) }
        let bubbles = avatars.map { CGRect(x: 434, y: $0.minY + 4, width: 70, height: 62) }
        let body = bubbles.map { CGRect(x: 452, y: $0.minY + 20, width: 30, height: 22) }
        let times = bubbles.map { CGRect(x: 516, y: $0.maxY - 20, width: 42, height: 16) }
        let masks = ChatLayout(width: 900, components: avatars + bubbles, lines: body + times, dividers: [332]).regions()
        #expect(avatars.allSatisfy { masks.contains($0) })
        #expect(!masks.contains { mask in (bubbles + times).contains { mask.intersects($0) } })
    }

    @Test(arguments: [true, false], [1, 2])
    func conversationListAtCropEdge(dark: Bool, scale: Int) throws {
        for inset in [0, 56] {
            try checkCroppedList(dark: dark, scale: scale, inset: inset)
        }
    }

    private func checkCroppedList(dark: Bool, scale: Int, inset: Int) throws {
        // The contact pane and the chat share the screenshot. Only the right
        // portion of each contact avatar survives the crop.
        let factor = CGFloat(scale)
        let window = CGRect(x: 0, y: 0, width: 1529, height: 651)
        let c = try #require(CGContext(data: nil, width: (1529 + 2 * inset) * scale,
            height: (651 + 2 * inset) * scale, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: CGFloat(inset) * factor, y: (window.height + CGFloat(inset)) * factor)
        c.scaleBy(x: factor, y: -factor)
        c.clip(to: window)
        func fill(_ r: CGRect, _ value: CGFloat, radius: CGFloat = 0) {
            c.setFillColor(gray: value, alpha: 1)
            c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.fillPath()
        }
        let ink: CGFloat = dark ? 0.92 : 0.08
        fill(window, dark ? 0.12 : 0.95)
        fill(CGRect(x: 0, y: 0, width: 433, height: window.height), dark ? 0.21 : 0.87)
        let icons = [45, 175, 305, 435, 565].map { CGRect(x: -23, y: $0, width: 72, height: 72) }
        let names = icons.map { CGRect(x: 69, y: $0.minY + 6, width: 102, height: 24) }
        let previews = icons.map { CGRect(x: 69, y: $0.minY + 48, width: 175, height: 20) }
        let times = icons.map { CGRect(x: 345, y: $0.minY + 7, width: 64, height: 20) }
        for icon in icons { fill(icon, ink, radius: 12) }
        for name in names {
            for i in 0..<4 { fill(CGRect(x: 69 + i * 26, y: Int(name.minY), width: 24, height: 24), ink) }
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
        let image = try #require(c.makeImage())
        let pixels = CGAffineTransform(scaleX: factor, y: factor).translatedBy(x: CGFloat(inset), y: CGFloat(inset))
        var recognized = names
        recognized.remove(at: 2) // The glyph fallback must still cover this name.
        let lines = (recognized + previews + times + [word, time]).map { $0.applying(pixels) }
        let masks = PrivacyScan.chatRegions(image, lines: lines)
        for box in icons + senders + names + [outgoing] {
            let visible = box.intersection(window)
            #expect(masks.contains { $0.contains(visible.insetBy(dx: 2, dy: 2).applying(pixels)) },
                    "missed identity at \(box.origin)")
        }
        for box in messages + previews + times + [reply, time] {
            #expect(!masks.contains { $0.intersects(box.applying(pixels)) }, "unexpected mask at \(box.origin)")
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

    @Test func timeDoesNotTurnAnIsolatedReplyIntoAnAvatar() {
        for value in ["01:17", "9：08", "Yesterday 20:17", "下午 1:07", "9:30 PM"] {
            #expect(PrivacyScan.isChatTime(value))
        }
        for value in ["ok", "12:67", "Example 09:20", "1:02 notes"] {
            #expect(!PrivacyScan.isChatTime(value))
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
