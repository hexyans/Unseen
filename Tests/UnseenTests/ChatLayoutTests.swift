import CoreGraphics
import Testing
@testable import Unseen

struct ChatLayoutTests {
    @Test(arguments: [true, false])
    func conversationTitleBelongsToTheMessagePane(incoming: Bool) {
        let contact = CGRect(x: 18, y: 94, width: 60, height: 60)
        let name = CGRect(x: 96, y: 96, width: 92, height: 24)
        let preview = CGRect(x: 96, y: 131, width: 112, height: 20)
        let search = CGRect(x: 38, y: 27, width: 45, height: 23)
        let sender = CGRect(x: incoming ? 370 : 1125, y: 112, width: 54, height: 54)
        let bubble = CGRect(x: incoming ? 444 : 875, y: 112, width: 232, height: 58)
        for x in [378, 715] {
            let title = CGRect(x: x, y: 19, width: 120, height: 29)
            let body = CGRect(x: bubble.minX + 14, y: 130, width: 110, height: 23)
            for dividers: [CGFloat] in [[349, 350], []] {
                let masks = ChatLayout(width: 1200, components: [contact, sender, bubble],
                                       lines: [search, title, name, preview, body], dividers: dividers).regions()
                #expect(masks.contains(title) && masks.contains(sender) && masks.contains(contact))
                #expect(!masks.contains { $0.intersects(search) || $0.intersects(preview) || $0.intersects(body) })
            }
        }
    }

    @Test func conversationTitleWithPortraitKeepsStatusLineClear() {
        let portrait = CGRect(x: 370, y: 12, width: 40, height: 40)
        let name = CGRect(x: 425, y: 14, width: 120, height: 20)
        let status = CGRect(x: 425, y: 39, width: 100, height: 16)
        let sender = CGRect(x: 370, y: 112, width: 54, height: 54)
        let bubble = CGRect(x: 444, y: 112, width: 232, height: 58)
        for lines in [[name], [name, status]] {
            let masks = ChatLayout(width: 1200, components: [portrait, sender, bubble],
                                   lines: lines, dividers: [350]).regions()
            #expect(masks.count == 3 && masks.contains(portrait) && masks.contains(sender) && masks.contains(name))
        }
    }

    @Test func titleSplitAtEmojiKeepsBothHalvesButNotStatusOrClock() {
        let avatar = CGRect(x: 300, y: 75, width: 38, height: 38)
        let bubble = CGRect(x: 350, y: 75, width: 202, height: 41)
        let left = CGRect(x: 306, y: 18, width: 45, height: 19)
        let right = CGRect(x: 360, y: 18, width: 74, height: 20)
        let status = CGRect(x: 307, y: 42, width: 130, height: 14)
        let clock = CGRect(x: 441, y: 19, width: 45, height: 17)
        let action = CGRect(x: 530, y: 18, width: 35, height: 19)
        for parts in [[left, right], [right, left]] {
            let masks = ChatLayout(width: 1000, components: [avatar, bubble],
                                   lines: parts + [status, clock, action], dividers: [282], times: [clock]).regions()
            #expect(masks.contains(left.union(right)))
            #expect(!masks.contains { $0.intersects(status) || $0.intersects(clock) || $0.intersects(action) })
        }
    }

    @Test func tallEmojiInNameNeedsIndependentEvidenceFromAnotherBubble() {
        let avatar = CGRect(x: 298, y: 97, width: 39, height: 39)
        let bubble = CGRect(x: 350, y: 75, width: 206, height: 61)
        let name = CGRect(x: 360, y: 77, width: 45, height: 19)
        let body = CGRect(x: 360, y: 104, width: 122, height: 20)
        let ink = [CGRect(x: 386, y: 77, width: 19, height: 19), CGRect(x: 360, y: 105, width: 17, height: 17)]
        let components = [avatar, bubble] + ink
        let first = ChatLayout(width: 1000, components: components, lines: [name, body], dividers: [282]).regions()
        #expect(first == [avatar])
        let peer = [avatar, bubble].map { $0.offsetBy(dx: 0, dy: 168) }
        let heading = CGRect(x: 360, y: 248, width: 38, height: 16)
        let message = CGRect(x: 360, y: 272, width: 172, height: 24)
        let masks = ChatLayout(width: 1000, components: components + peer, lines: [name, body, heading, message],
                               dividers: [282]).regions()
        #expect(masks.contains(name) && masks.contains(heading))
        #expect(!masks.contains { $0.intersects(body) || $0.intersects(message) })
    }

    @Test func bottomAlignedAvatarAndGroupNameInsideBubble() {
        let sender = CGRect(x: 370, y: 116, width: 54, height: 54)
        let bubble = CGRect(x: 444, y: 91, width: 420, height: 79)
        let name = CGRect(x: 458, y: 94, width: 78, height: 24)
        let body = CGRect(x: 458, y: 130, width: 230, height: 27)
        let clock = CGRect(x: 805, y: 148, width: 43, height: 16)
        let glyphs = [461, 479, 497, 515].map { CGRect(x: $0, y: 99, width: 16, height: 17) }
        for labels in [[name, body, clock], [body, clock]] {
            let masks = ChatLayout(width: 1200, components: [sender, bubble] + glyphs,
                                   lines: labels, dividers: [350], times: [clock]).regions()
            #expect(masks.contains(sender))
            #expect(masks.contains { $0.contains(glyphs[0]) && $0.contains(glyphs[3]) })
            #expect(!masks.contains { $0.intersects(body) || $0.intersects(clock) })
        }
        // A wrapped message can have the same outer bounds as a named one.
        let wrapped = [body.offsetBy(dx: 0, dy: -28), body, clock]
        let masks = ChatLayout(width: 1200, components: [sender, bubble], lines: wrapped,
                               dividers: [350], times: [clock]).regions()
        #expect(masks == [sender])
        let fullLine = CGRect(x: 458, y: 96, width: 392, height: 27)
        let wide = ChatLayout(width: 1200, components: [sender, bubble], lines: [fullLine, body],
                              dividers: [350]).regions()
        #expect(wide == [sender])
        // A manual line break can leave a short first line without a sender label.
        let firstLine = CGRect(x: 458, y: 96, width: 150, height: 27)
        let lowerGlyphs = glyphs.map { $0.offsetBy(dx: 0, dy: 34) }
        let bothRows = glyphs + lowerGlyphs
        for ink in [[], glyphs, lowerGlyphs, bothRows] {
            let manual = ChatLayout(width: 1200, components: [sender, bubble] + ink,
                                    lines: [firstLine, body, clock], dividers: [350], times: [clock]).regions()
            #expect(manual == [sender])
        }
        for count in [2, 3] {
            func copies(_ items: [CGRect]) -> [CGRect] {
                (0..<count).flatMap { row in items.map { $0.offsetBy(dx: 0, dy: 110 * CGFloat(row)) } }
            }
            let identical = ChatLayout(width: 1200, components: copies([sender, bubble] + bothRows),
                                       lines: copies([firstLine, body, clock]), dividers: [350],
                                       times: copies([clock])).regions()
            #expect(identical == copies([sender]))
        }
        // The same heading on a second, clearly labelled bubble supplies
        // evidence that a first row with ambiguous font metrics is a name.
        let equalSize = CGRect(x: name.minX, y: firstLine.minY, width: name.width, height: firstLine.height)
        let more = [sender, bubble].map { $0.offsetBy(dx: 0, dy: 110) }
        let peer = [name, body].map { $0.offsetBy(dx: 0, dy: 110) }
        let repeated = ChatLayout(width: 1200, components: [sender, bubble] + bothRows + more,
                                  lines: [equalSize, body] + peer, dividers: [350]).regions()
        #expect(repeated.contains { $0.contains(equalSize) })
        #expect(!repeated.contains { $0.intersects(body) || $0.intersects(peer[1]) })
    }

    @Test func bodyGlyphsInFaintBubblesAreNotNames() {
        let senders = [96, 206, 316].map { CGRect(x: 370, y: $0, width: 54, height: 54) }
        let text = senders.map { CGRect(x: 454, y: $0.minY + 14, width: 180, height: 24) }
        let strokes = text.map { CGRect(x: 454, y: $0.minY + 1, width: 12, height: 13) }
        let masks = ChatLayout(width: 1200, components: senders + strokes, lines: text, dividers: [350]).regions()
        #expect(masks == senders)
    }

    @Test(arguments: [54, 70])
    func shortRepliesWithNoVisiblePaneDivider(bubbleWidth: Int) {
        let avatars = [40, 160].map { CGRect(x: 360, y: $0, width: 60, height: 60) }
        let initials = avatars.map { $0.insetBy(dx: 15, dy: 19) }
        let replies = avatars.map { CGRect(x: 434, y: $0.minY + 4, width: CGFloat(bubbleWidth), height: 64) }
        let text = replies.map { CGRect(x: $0.midX - 12, y: $0.minY + 20, width: 24, height: 22) }
        let times = replies.map { CGRect(x: $0.maxX + 12, y: $0.maxY - 18, width: 42, height: 16) }
        let masks = ChatLayout(width: 900, components: avatars + replies, lines: initials + text + times,
                               times: times).regions()
        #expect(masks == avatars)
    }

    @Test(arguments: [(260, 1), (282, 2), (320, 1)])
    func outgoingReplyInNarrowCrop(width: Int, scale: Int) {
        // The crop retains a 56-point window shadow beyond the right pane edge.
        let pixels = CGAffineTransform(scaleX: CGFloat(scale) / 2, y: CGFloat(scale) / 2)
            .translatedBy(x: CGFloat(width - 260) * 2, y: 0)
        let avatar = CGRect(x: 278, y: 1196, width: 130, height: 141).applying(pixels).integral
        let artwork = CGRect(x: 306, y: 1224, width: 85, height: 85).applying(pixels).integral
        let reply = CGRect(x: 74, y: 1208, width: 177, height: 149).applying(pixels).integral
        let word = CGRect(x: 120, y: 1258, width: 64, height: 44).applying(pixels)
        let clock = CGRect(x: -64, y: 1298, width: 120, height: 36).applying(pixels)
        let times = clock.minX >= 0 ? [clock] : []
        let masks = ChatLayout(width: CGFloat(width * scale), components: [reply, avatar, artwork],
                               lines: [word] + times, dividers: [avatar.maxX], times: times).regions()
        #expect(masks == [avatar])
    }

    @Test func oversizedOutgoingPortraitRequiresASeparateTextReply() {
        let avatar = CGRect(x: 278, y: 1196, width: 130, height: 141)
        let reply = CGRect(x: 74, y: 1208, width: 177, height: 149)
        let word = CGRect(x: 120, y: 1258, width: 64, height: 44)
        func masks(_ items: [CGRect], _ lines: [CGRect], dividers: [CGFloat] = [408],
                   times: [CGRect] = []) -> [CGRect] {
            ChatLayout(width: 520, components: items, lines: lines, dividers: dividers, times: times).regions()
        }
        let row = [reply, avatar]
        #expect(masks(row, []).isEmpty)
        #expect(masks([avatar], [word]).isEmpty)
        #expect(masks([avatar, avatar.offsetBy(dx: -190, dy: 0)], [word]).isEmpty)
        #expect(masks(row, [reply]).isEmpty)
        #expect(masks(row, [word], dividers: []).isEmpty)
        #expect(masks(row, [word], dividers: [260, 408]).isEmpty)
        #expect(masks(row, [word, avatar]).isEmpty)
        #expect(masks(row + [avatar.insetBy(dx: 0, dy: -22)], [word]).isEmpty)
        #expect(masks(row + [reply.insetBy(dx: -6, dy: -18)], [word]).isEmpty)

        // A row of level buttons or a label above the portrait is not a reply.
        let wide = CGRect(x: 263, y: 1196, width: 145, height: 141)
        #expect(masks([reply, wide], [word]).isEmpty)
        #expect(masks([reply.offsetBy(dx: 0, dy: -12), avatar], [word]).isEmpty)
        #expect(masks([reply.offsetBy(dx: 0, dy: -47), avatar], [word.offsetBy(dx: 0, dy: -47)]).isEmpty)

        // Allow an inset monogram and a slightly shifted OCR box for the reply.
        let initials = CGRect(x: 312, y: 1245, width: 62, height: 44)
        let levelButton = CGRect(x: 74, y: 1208, width: 177, height: 117)
        let buttonLabel = CGRect(x: 120, y: 1245, width: 64, height: 44)
        #expect(masks([levelButton, avatar], [buttonLabel, initials]).isEmpty)
        #expect(ChatLayout(width: avatar.maxX, components: row, lines: [word]).regions() == [avatar])
        #expect(masks(row, [word.offsetBy(dx: -9, dy: 6), initials]) == [avatar])
        #expect(masks(row, [word], times: [initials]).isEmpty)
        #expect(masks(row, [word, initials.insetBy(dx: -11, dy: 0)]).isEmpty)

        // The sides of both tiles can span most of a one-row crop.
        let edges: [CGFloat] = [74, 250, 278, 408]
        let clock = CGRect(x: 0, y: 1298, width: 56, height: 36)
        #expect(masks(row, [clock, word, initials], dividers: edges) == [avatar])
        #expect(masks(row, [clock], dividers: edges).isEmpty)
        #expect(masks(row, [word], dividers: edges, times: [word]).isEmpty)
        #expect(masks(row, [word], dividers: [74, 220, 250, 278, 408]).isEmpty)

        // A small tab raises the right button's top while the bottoms stay level.
        let buttons = [CGRect(x: 74, y: 1208, width: 177, height: 129), avatar]
        let label = CGRect(x: 120, y: 1250, width: 64, height: 44)
        #expect(masks(buttons, [label, label.offsetBy(dx: 192, dy: 0)]).isEmpty)

        // One cropped pair cannot identify a title or establish a whole column.
        let banner = CGRect(x: 128, y: 28, width: 265, height: 88)
        let caption = CGRect(x: 180, y: 47, width: 160, height: 46)
        #expect(masks(row + [banner], [word, caption]) == [avatar])
        #expect(masks(row + [CGRect(x: 278, y: 0, width: 130, height: 50)], [word]) == [avatar])
    }

    @Test(arguments: [false, true])
    func oversizedOCRBesideATimedReply(merged: Bool) {
        let avatar = CGRect(x: 1464, y: 542, width: 65, height: 71)
        let bubble = CGRect(x: merged ? 1385 : 1354, y: 548, width: merged ? 66 : 97, height: 75)
        let clock = CGRect(x: bubble.minX - 72, y: 593, width: 63, height: 21)
        // Light-on-dark OCR returned either one large dot over the portrait,
        // or a single observation spanning both the reply and the portrait.
        let labels = merged ? [CGRect(x: 1400, y: 548, width: 127, height: 62)] : [
            CGRect(x: 1471, y: 551, width: 56, height: 56), CGRect(x: 1375, y: 571, width: 59, height: 30)
        ]
        func masks(_ items: [CGRect], times: [CGRect]) -> [CGRect] {
            ChatLayout(width: 1529, components: items, lines: labels + times,
                       dividers: [433], times: times).regions()
        }
        #expect(masks([avatar, bubble], times: [clock]) == [avatar])
        #expect(masks([bubble], times: [clock]).isEmpty)
        #expect(masks([avatar, bubble], times: []).isEmpty)
    }

    @Test(arguments: [12, 24])
    func twoPrintedGlyphsBesideAClockAreNotAPortraitAndReply(clockHeight: Int) {
        let glyphs = [16, 50].map { CGRect(x: $0, y: 76, width: 28, height: 28) }
        let clock = CGRect(x: 88, y: 91 - clockHeight / 2, width: 55, height: clockHeight)
        for text in [CGRect(x: 14, y: 74, width: 66, height: 32), CGRect(x: 17, y: 76, width: 61, height: 28)] {
            let masks = ChatLayout(width: 600, components: glyphs, lines: [text, clock], times: [clock]).regions()
            #expect(masks.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func compactRepliesMergedWithTheirPortraits(incoming: Bool) {
        let avatars = [75, 243, 411, 579].map { CGRect(x: 942, y: $0, width: 39, height: 39) }
        let bubbles = zip(avatars, [748, 769, 796, 715]).map { avatar, x in
            CGRect(x: CGFloat(x), y: avatar.minY, width: CGFloat(932 - x), height: 42)
        }
        // Vision joined the first, third and fourth replies to the avatar.
        // Only the second row has a cleanly recognized message.
        let lines = [CGRect(x: 757, y: 75, width: 218, height: 38),
                     CGRect(x: 775, y: 252, width: 136, height: 23),
                     CGRect(x: 800, y: 407, width: 184, height: 46),
                     CGRect(x: 721, y: 574, width: 261, height: 48)]
        let glyph = CGRect(x: 942, y: 663, width: 39, height: 39)
        let footer = CGRect(x: 805, y: 661, width: 180, height: 44)
        func placed(_ rect: CGRect) -> CGRect {
            guard incoming else { return rect }
            return CGRect(x: 1000 - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
        }
        let masks = ChatLayout(width: 1000, components: (avatars + bubbles + [glyph]).map(placed),
                               lines: (lines + [footer]).map(placed), dividers: incoming ? [717, 718] : [282, 283]).regions()
        #expect(masks.count == avatars.count && avatars.allSatisfy { masks.contains(placed($0)) })
        #expect(!masks.contains { mask in (bubbles + [footer]).contains { mask.intersects(placed($0)) } })
    }

    @Test func croppedLastLineDoesNotBecomeATitle() {
        let previous = CGRect(x: 74, y: 0, width: 376, height: 38)
        let last = CGRect(x: 86, y: 8, width: 258, height: 18)
        let other = CGRect(x: 480, y: 156, width: 44, height: 44)
        let reply = CGRect(x: 219, y: 158, width: 247, height: 44)
        let masks = ChatLayout(width: 540, components: [previous, other, reply], lines: [last]).regions()
        #expect(masks == [other])
    }

    @Test(arguments: [12, 72])
    func timeShapedListNamesAndPartiallyRecognizedColumns(visible: Int) {
        let icons = [50, 180, 310].map { CGRect(x: 0, y: $0, width: visible, height: 72) }
        let titles = icons.map { CGRect(x: $0.maxX + 20, y: $0.minY + 6, width: 68, height: 24) }
        let previews = icons.map { CGRect(x: $0.maxX + 20, y: $0.minY + 47, width: 96, height: 20) }
        let clocks = icons.map { CGRect(x: 210, y: $0.minY + 7, width: 52, height: 18) }
        let masks = ChatLayout(width: 280, components: icons, lines: titles + [previews[0], previews[2]] + clocks,
                               times: [titles[0]] + clocks).regions()
        #expect((icons + titles).allSatisfy { masks.contains($0) })
        #expect(!masks.contains { mask in (previews + clocks).contains { mask.intersects($0) } })
    }

    @Test func conversationListCroppedPastTheAvatars() {
        let names = [48, 178, 308].map { CGRect(x: 12, y: $0, width: 110, height: 32) }
        let previews = names.map { CGRect(x: 12, y: $0.minY + 42, width: 135, height: 25) }
        let times = names.map { CGRect(x: 264, y: $0.minY + 5, width: 54, height: 19) }
        let sender = CGRect(x: 375, y: 84, width: 70, height: 70)
        let bubble = CGRect(x: 473, y: 90, width: 180, height: 74)
        func masks(_ components: [CGRect], _ times: [CGRect]) -> [CGRect] {
            ChatLayout(width: 1440, components: components, lines: names + previews + times,
                       dividers: [342], times: times).regions()
        }
        let detected = masks([sender, bubble], times)
        #expect(names.allSatisfy { detected.contains($0) })
        #expect(!detected.contains { mask in (previews + times).contains { mask.intersects($0) } })
        #expect(masks([], times).isEmpty)
        #expect(masks([sender, bubble], []) == [sender])
    }

    @Test func verticallyCroppedContactsKeepNamesSeparateFromPreviews() throws {
        let c = try #require(CGContext(data: nil, width: 440, height: 402, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: 402)
        c.scaleBy(x: 1, y: -1)
        let bounds = CGRect(x: 0, y: 0, width: 440, height: 402)
        let icons = [-30, 100, 230, 360].map { CGRect(x: 12, y: $0, width: 72, height: 72) }
        let names = icons.dropFirst().map { CGRect(x: 104, y: $0.minY + 6, width: 102, height: 24) }
        let previews = icons.dropLast().map { CGRect(x: 104, y: $0.minY + 48, width: 122, height: 20) }
        c.setFillColor(gray: 0.16, alpha: 1)
        c.fill(bounds)
        c.setFillColor(gray: 0.77, alpha: 1)
        c.fill(icons)
        // A false OCR observation on the portrait should not break its column.
        let inside = icons[1].insetBy(dx: -4, dy: -4)
        let masks = PrivacyScan.chatRegions(try #require(c.makeImage()), lines: names + previews + [inside])
        #expect((icons + names).allSatisfy { target in masks.contains { $0.contains(target.intersection(bounds)) } })
        #expect(!masks.contains { mask in previews.contains { mask.intersects($0) } })
    }
}
