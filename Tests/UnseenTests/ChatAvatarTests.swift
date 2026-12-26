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
