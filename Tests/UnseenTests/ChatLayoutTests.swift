import CoreGraphics
import Testing
@testable import Unseen

struct ChatLayoutTests {
    @Test func wideReplyNeedsOneLineAndNoInteriorDivider() {
        let sender = CGRect(x: 16, y: 10, width: 44, height: 44)
        let bubble = CGRect(x: 65, y: 10, width: 751, height: 44)
        let left = CGRect(x: 79, y: 24, width: 90, height: 16)
        let center = CGRect(x: 364, y: 24, width: 86, height: 16)
        let right = CGRect(x: 677, y: 24, width: 110, height: 16)
        let line = [left, center, right]
        func matches(_ ink: [CGRect], dividers: [CGFloat] = []) -> Bool {
            let layout = ChatLayout(width: 832, components: [sender] + ink, lines: line, dividers: dividers)
            return layout.isWideReply(bubble, among: [bubble])
        }
        #expect(matches(line, dividers: [65, 816]))
        #expect(!matches(line, dividers: [350]))
        #expect(!matches([left, right]))
        #expect(!matches([left, center.offsetBy(dx: 0, dy: 12), right]))
        #expect(!matches([]))
    }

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

    @Test func readReplyNeedsAnIndependentSenderAndVisibleLetters() {
        let sender = CGRect(x: 16, y: 76, width: 70, height: 70)
        let bubble = CGRect(x: 105, y: 81, width: 172, height: 72)
        let box = CGRect(x: 696, y: 210, width: 88, height: 74)
        let word = CGRect(x: 719, y: 235, width: 32, height: 22)
        let receipt = CGRect(x: 639, y: 255, width: 48, height: 18)
        let rows = [sender, bubble, box]
        func masks(_ marks: [CGRect], dividers: [CGFloat] = [], senderColumn: [CGRect] = [],
                   label: CGRect = receipt, plain: Bool = true) -> [CGRect] {
            ChatLayout(width: 800, components: rows + marks + [label] + senderColumn,
                       lines: [word, label], dividers: dividers, height: 360, receipts: [label],
                       plainReply: { $0 == box && $1 == label && $2.contains(word) && plain }).regions()
        }
        #expect(masks([word]) == [sender])
        #expect(masks([word], plain: false).contains(box))
        #expect(masks([word], dividers: [420]).contains(box))
        #expect(masks([]).contains(box))
        #expect(masks([word, CGRect(x: 709, y: 220, width: 14, height: 6)]).contains(box))
        let name = receipt.offsetBy(dx: 0, dy: -42)
        let named = masks([word], label: name)
        #expect(named.contains(box) && named.contains(name))

        let peer = box.offsetBy(dx: 0, dy: -112)
        let outgoing = CGRect(x: 450, y: 104, width: 226, height: 74)
        let confirmed = masks([word], senderColumn: [peer, outgoing])
        #expect(confirmed.contains(peer) && confirmed.contains(box))
        // The apparent reply still anchors an unreadable crop at the top.
        let crop = CGRect(x: 696, y: 0, width: 88, height: 21)
        let cropped = masks([word, crop])
        #expect(cropped.contains(crop) && !cropped.contains(box))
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

    @Test(arguments: [1, 2], [false, true])
    func topClippedContactNameKeepsOnlyTheRemainingInk(scale: Int, dark: Bool) throws {
        // Seven points of a 24-point name remain. Test the final normalized
        // masks, including padding, without relying on system OCR.
        let factor = CGFloat(scale)
        let pixels = CGAffineTransform(scaleX: factor, y: factor)
        let icons = [0, 107, 237].map { CGRect(x: 56, y: $0, width: 49, height: $0 == 0 ? 49 : 72) }
        let names = [0, 113, 243].map { CGRect(x: 125, y: $0, width: 102, height: $0 == 0 ? 7 : 24) }
        let previews = [25, 155, 285].map { CGRect(x: 125, y: $0, width: 175, height: 20) }
        enum Detail: CaseIterable { case glyphs, bar, rule, blank, onePeer, noPreview, time }
        let details: [Detail] = scale == 2 && dark ? Detail.allCases : [.glyphs]
        for detail in details {
            let c = try #require(CGContext(data: nil, width: 1641 * scale, height: 561 * scale,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.translateBy(x: 0, y: CGFloat(c.height))
            c.scaleBy(x: factor, y: -factor)
            c.setFillColor(gray: dark ? 0.21 : 0.87, alpha: 0.25)
            c.fill(CGRect(x: 56, y: 0, width: 433, height: 561))
            c.setFillColor(gray: dark ? 0.92 : 0.08, alpha: 1)
            c.fill(icons)
            for (row, name) in names.enumerated() {
                if row == 0 && detail == .blank { continue }
                if row == 0 && detail == .bar { c.fill(name); continue }
                let height = row == 0 && detail == .rule ? 2 : name.height
                for j in 0..<4 {
                    c.fill(CGRect(x: name.minX + CGFloat(26 * j), y: name.minY, width: 24, height: height))
                }
            }
            let image = try #require(c.makeImage())
            let points = CGAffineTransform(scaleX: 1641, y: 561)
            for partial in detail == .glyphs ? [false, true] : [true] {
                let words = names.dropFirst(partial ? 0 : 1) + previews.dropFirst(detail == .noPreview ? 1 : 0)
                let fragments = words.filter { detail != .onePeer || $0.minY < 200 }.map {
                    let rect = $0.applying(pixels)
                    return SensitiveTextBounds.Fragment(text: "sample", frame: rect) { _ in rect }
                }
                let times = detail == .time ? [names[0].applying(pixels)] : []
                let regions = try PrivacyScan.regions(in: image, fragments: fragments, times: times,
                                                      facesAndCodes: [], reread: { [] })
                let masks = regions.map { $0.applying(points) }
                if detail == .glyphs {
                    for target in icons + names {
                        #expect(masks.contains { $0.contains(target) })
                    }
                } else {
                    #expect(!masks.contains { $0.intersects(names[0]) }, "\(detail), partial=\(partial)")
                }
                #expect(!masks.contains { mask in previews.contains { mask.intersects($0) } })
            }
        }
    }

    @Test func trailingClockAndPreviewLimitACroppedName() {
        let icon = CGRect(x: 0, y: 0, width: 50, height: 54)
        let peer = CGRect(x: 0, y: 111, width: 50, height: 82)
        let preview = CGRect(x: 69, y: 29, width: 175, height: 20)
        let name = CGRect(x: 69, y: 117, width: 102, height: 24)
        let body = CGRect(x: 69, y: 159, width: 175, height: 20)
        let clock = CGRect(x: 336, y: 118, width: 64, height: 20)
        let stamp = CGRect(x: 336, y: 118, width: 65, height: 21)
        let edge = CGRect(x: 336, y: 0, width: 65, height: 9)
        let title = CGRect(x: 69, y: 0, width: 259, height: 11)

        // Only one intact contact survives. The avatar contour extends
        // downwards, so project from the text rows, not the avatar bottom.
        func check(_ extra: [CGRect], _ labels: [CGRect], _ dividers: [CGFloat],
                   knownTime: Bool = false, cover: Bool = false, letterHeight: Int = 12) {
            let letters = (0..<10).map { CGRect(x: 69 + 26 * $0, y: 0, width: 25, height: letterHeight) }
            let layout = ChatLayout(width: 1529, components: [icon, peer] + letters + extra,
                                    lines: labels, dividers: dividers, times: knownTime ? [clock] : [], height: 253)
            let masks = layout.regions()
            if cover {
                #expect(masks.contains { $0.contains(title) })
            } else {
                #expect(!masks.contains { $0.intersects(title) })
            }
            for keep in [preview, body, edge, clock] {
                #expect(!masks.contains { $0.intersects(keep) })
            }
        }
        let labels = [preview, name, body, clock]
        check([stamp, edge], labels, [433], cover: true)
        // Without the clock the short strokes do not match the projected height.
        check([stamp, edge], labels, [433], letterHeight: 7)
        check([edge], labels, [433], knownTime: true, cover: true)
        check([stamp, edge], labels, [])
        check([edge], labels, [433])
        check([stamp], labels, [433])
        check([stamp, edge], [preview, name, body], [433])
        check([stamp, edge.offsetBy(dx: 7, dy: 0)], labels, [433])
        check([stamp, edge], [preview.offsetBy(dx: 0, dy: 5), name, body, clock], [433])
    }

    @Test func neighbouringLabelIsNotPartOfACroppedName() {
        let top = CGRect(x: 0, y: 0, width: 49, height: 49)
        let peers = [107, 237].map { CGRect(x: 0, y: $0, width: 49, height: 72) }
        let names = peers.map { CGRect(x: 69, y: $0.minY + 6, width: 102, height: 24) }
        let previews = peers.map { CGRect(x: 69, y: $0.minY + 48, width: 175, height: 20) }
        let word = CGRect(x: 139, y: 0, width: 60, height: 7)
        let letters = [69, 95].map { CGRect(x: $0, y: 0, width: 24, height: 7) }
        let title = letters[0].union(letters[1])
        func masks(_ rows: [CGRect], y: CGFloat) -> [CGRect] {
            let preview = CGRect(x: 69, y: y, width: 175, height: 20)
            return ChatLayout(width: 1529, components: [top, word] + rows + letters,
                              lines: [preview, word] + names + previews, dividers: [433], height: 367).regions()
        }
        let normal = masks(peers, y: 25)
        #expect(normal.contains(title))
        #expect(!normal.contains { $0.intersects(word) })
        #expect(!masks(peers, y: 20).contains { $0.intersects(title) })
        #expect(!masks([peers[0], peers[0]], y: 25).contains { $0.intersects(title) })

        // The preview extends under the clock. OCR split the lower times
        // from their names, and the cropped clock left two groups of digits.
        let longPreview = CGRect(x: 69, y: 25, width: 290, height: 20)
        let longName = (0..<10).map { CGRect(x: 69 + 26 * $0, y: 0, width: 25, height: 7) }
        let clocks = peers.map { CGRect(x: 336, y: $0.minY + 7, width: 64, height: 20) }
        let digits = [CGRect(x: 336, y: 0, width: 28, height: 5), CGRect(x: 372, y: 0, width: 29, height: 5)]
        let result = ChatLayout(width: 1529, components: [top] + peers + longName + digits,
                                lines: [longPreview] + names + previews, dividers: [433], times: clocks, height: 367).regions()
        #expect(result.contains { $0.contains(CGRect(x: 69, y: 0, width: 259, height: 7)) })
        #expect(!result.contains { $0.intersects(digits[0].union(digits[1])) })
    }

    @Test func bottomContactNeedsTwoAlignedRowsAndASeparateName() {
        // At 1× the contour rounds to whole points. Downsampling the 2× crop
        // puts the name's center just below the portrait's title band.
        let rounded = CGRect(x: 0, y: 621, width: 49, height: 52)
        let part = CGRect(x: 0, y: 620.34375, width: 49.6275, height: 52.490625)
        let name = CGRect(x: 68, y: 627, width: 102, height: 24)
        let preview = CGRect(x: 68, y: 669, width: 175, height: 4)
        let clock = CGRect(x: 344, y: 628, width: 64, height: 20)
        let peers = [361, 491].map { CGRect(x: 0, y: $0, width: 50, height: 73) }
        let names = peers.map { CGRect(x: 68, y: $0.minY + 6, width: 102, height: 24) }
        let bodies = peers.map { CGRect(x: 68, y: $0.minY + 48, width: 175, height: 20) }
        func check(_ icons: [CGRect], _ labels: [CGRect], times: [CGRect] = [], dividers: [CGFloat] = [431],
                   clear: [CGRect] = [clock], expected: CGRect? = nil, portrait: CGRect = part) {
            let scale: CGFloat = portrait == rounded ? 1 : 2
            let tx = CGAffineTransform(scaleX: scale, y: scale)
            let layout = ChatLayout(width: 1527 * scale, components: ([portrait] + icons).map { $0.applying(tx) },
                                    lines: (names + bodies + labels).map { $0.applying(tx) },
                                    dividers: dividers.map { $0 * scale }, times: times.map { $0.applying(tx) },
                                    height: 673 * scale)
            let masks = layout.regions()
            if let expected {
                #expect(masks.filter { $0.contains(expected.applying(tx)) }.count == 1)
                #expect(masks.contains { $0.contains(portrait.applying(tx)) })
            } else {
                #expect(!masks.contains { $0.intersects(name.applying(tx)) })
            }
            for keep in bodies + [preview] + clear {
                #expect(!masks.contains { $0.intersects(keep.applying(tx)) })
            }
        }
        check(peers, [name], expected: name, portrait: rounded)
        check(peers, [name], expected: name)
        check(peers.reversed(), [preview, clock, name], times: [clock], expected: name)
        let fragment = CGRect(x: 67, y: 661, width: 175, height: 10)
        check(peers, [fragment, name], clear: [clock, fragment], expected: name)
        check([peers[0]], [name])
        check([peers[0], peers[0]], [name])
        check(peers, [name], dividers: [])
        check(peers, [preview, clock], times: [clock])
        let body = name.offsetBy(dx: 0, dy: 6)
        check(peers, [body], clear: [clock, body])
        check(peers + [CGRect(x: 62, y: 624, width: 114, height: 30)], [name])
        check(peers, [name.union(clock)], times: [clock])
        let merged = name.union(clock)
        let marks = peers.map { clock.offsetBy(dx: 0, dy: $0.minY + 7 - clock.minY) }
        let row = peers + marks + [name, clock]
        check(row, [merged], expected: name, portrait: rounded)
        check(row, [merged, fragment], times: [clock], clear: [clock, fragment], expected: name, portrait: rounded)
        // A nickname ending in " 12:34" can itself supply the only time observation.
        let stem = CGRect(x: 68, y: 627, width: 268, height: 24)
        let suffix = CGRect(x: 344, y: 627, width: 64, height: 24)
        for portrait in [rounded, part] {
            check(peers + [stem, suffix], [merged], times: [suffix], clear: [], expected: merged, portrait: portrait)
        }
        let paddedClock = CGRect(x: 340, y: 628, width: 68, height: 20)
        check(row, [merged], times: [paddedClock], expected: name, portrait: rounded)
        check(row, [merged], times: [paddedClock], expected: name)
        check(peers + [name, clock, marks[1]], [merged], expected: name)
        check(Array(peers.reversed()) + [name, clock], [merged, marks[0]], expected: name)
        check(peers + [name, clock], [merged], times: [clock], expected: name)
        // The OCR suffix gives the end of a long or multi-word name.
        let long = CGRect(x: 68, y: 627, width: 259, height: 24)
        check(peers + [long, clock], [merged], times: [clock], expected: long)
        let tail = CGRect(x: 210, y: 627, width: 90, height: 24)
        check(row + [tail], [merged], times: [clock], expected: name.union(tail))
        let early = CGRect(x: 357, y: 628, width: 51, height: 20)
        check(peers + [name, early], [merged], times: marks, expected: name)
        check(peers + [name, early], [merged], times: [marks[0]], clear: [], expected: merged)
        // Require an actual gap and a separate reference before splitting
        // a long name whose last letters match the shape of a clock.
        let rest = CGRect(x: 210, y: 627, width: 130, height: 24)
        check(row + [rest], [merged], clear: [], expected: merged, portrait: rounded)
        check(peers + [name, clock], [merged], clear: [], expected: merged, portrait: rounded)
        check(row + [rest], [merged], clear: [], expected: merged)
        check(peers + [name, clock], [merged], clear: [], expected: merged)
        // A separate label may still sit inside the final mask's padding.
        let close = clock.offsetBy(dx: -173, dy: 0)
        check(peers, [name, close], times: [close], clear: [clock, close])
        // The other row may supply only timestamp glyphs, without OCR.
        let digits = (0..<5).map { CGRect(x: 344 + 13 * $0, y: 498, width: 12, height: 20) }
        check(peers + [name, clock] + digits, [merged], expected: name)
        check(peers + [name, clock], [merged], times: [marks[1]], expected: name)
        let joined = CGRect(x: 320, y: 498, width: 22, height: 20)
        check(peers + [name, clock, joined] + digits, [merged], clear: [], expected: merged)
        check(peers + [name, clock, joined] + digits, [merged, marks[1]], clear: [], expected: merged,
              portrait: rounded)
        let lower = CGRect(x: 68, y: 652, width: 175, height: 20)
        check(peers, [name, lower], clear: [clock, lower])
    }

    @Test(arguments: [(1, false), (2, true)])
    func topClippedSenderRequiresAnOppositeSenderInTheSamePane(scale: Int, mirror: Bool) {
        // Only 31 points of a 70-point portrait remain. There is no intact
        // portrait in this column, but the sender across the chat is visible.
        let part = CGRect(x: 511, y: 0, width: 72, height: 33)
        let target = CGRect(x: 511, y: 0, width: 70, height: 31)
        let bubble = CGRect(x: 600, y: 0, width: 171, height: 39)
        let peer = CGRect(x: 1520, y: 198, width: 65, height: 70)
        let reply = CGRect(x: 1418, y: 204, width: 88, height: 74)
        let word = CGRect(x: 1441, y: 229, width: 32, height: 22)
        let stamp = CGRect(x: 1349, y: 249, width: 60, height: 18)
        let factor = CGFloat(scale)
        let tx = CGAffineTransform(a: mirror ? -factor : factor, b: 0, c: 0, d: factor,
                                   tx: mirror ? 1641 * factor : 0, ty: 0)
        func check(_ body: CGRect = bubble, other: [CGRect] = [peer, reply], edges: [CGFloat] = [489, 1585],
                   lines: [CGRect] = [word, stamp], times: [CGRect] = [stamp], cover: Bool = false) {
            let layout = ChatLayout(width: 1641 * factor, components: ([part, body] + other).map { $0.applying(tx) },
                                    lines: lines.map { $0.applying(tx) },
                                    dividers: edges.map { (mirror ? 1641 - $0 : $0) * factor }.sorted(),
                                    times: times.map { $0.applying(tx) }, height: 363 * factor)
            let masks = layout.regions()
            if cover {
                #expect(masks.contains { $0.contains(target.applying(tx)) })
                #expect(masks.contains { $0.contains(peer.applying(tx)) })
            } else {
                #expect(!masks.contains { $0.intersects(target.applying(tx)) })
            }
            let fixed = [body] + (other.contains(reply) ? [reply, word, stamp] : [])
            let extra = (lines + times).filter { !fixed.contains($0) }
            for keep in fixed + extra {
                #expect(!masks.contains { $0.intersects(keep.applying(tx)) })
            }
        }
        check(cover: true)
        check(times: [], cover: true)
        check(lines: [], times: [], cover: true)
        check(bubble.offsetBy(dx: -2, dy: 0), cover: true)
        let glyphs = [614, 648, 682].map { CGRect(x: $0, y: 0, width: 30, height: 12) }
        let file = [CGRect(x: 614, y: 0, width: 98, height: 12), CGRect(x: 614, y: 17, width: 62, height: 12)]
        check(other: [peer, reply] + glyphs, lines: [word, stamp, file[0]], cover: true)
        check(edges: [489, 850, 1585])
        check(edges: [489, 583, 1585])
        // Near the far edge, but facing out of the conversation.
        let icon = CGRect(x: 1457, y: 198, width: 62, height: 62)
        let card = CGRect(x: 1526, y: 204, width: 58, height: 102)
        check(other: [icon, card], lines: [CGRect(x: 1531, y: 229, width: 40, height: 22)], times: [])
        check(other: [])
        check(other: [peer])
        check(CGRect(x: 600, y: 0, width: 171, height: 33))
        check(bubble.offsetBy(dx: 0, dy: 4))
        check(bubble.offsetBy(dx: -14, dy: 0))
        check(lines: [word, stamp, CGRect(x: 517, y: 34, width: 65, height: 15)])
        check(times: [stamp, CGRect(x: 516, y: 8, width: 62, height: 18)])
        check(lines: [word, stamp, CGRect(x: 517, y: 4, width: 57, height: 17)])
        check(lines: [word, stamp, bubble])
        check(lines: [word, stamp] + file)
        check(other: [peer, reply] + file, lines: [], times: [])
        check(other: [peer, reply, file[1]] + glyphs, lines: [word, stamp, file[1]])
        check(other: [peer, reply, CGRect(x: 590, y: 0, width: 196, height: 49)])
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
