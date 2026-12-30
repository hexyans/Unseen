import CoreGraphics

/// Top-left pixels, measured relative to the avatar rather than a fixed screen scale.
struct ChatLayout {
    let width: CGFloat
    let components: [CGRect]
    let lines: [CGRect]
    var dividers: [CGFloat] = []
    var times: [CGRect] = []
    var height: CGFloat? = nil
    var receipts: [CGRect] = []
    var plainReply: (CGRect, CGRect, CGRect) -> Bool = { _, _, _ in false }

    /// Distance to the edge on the avatar side of the message, including internal panes.
    private func margin(_ box: CGRect, rightward: Bool, ignoringOutline: Bool = false) -> CGFloat {
        let inset = ignoringOutline ? box.height * 0.04 : 0
        if rightward {
            return box.minX - (dividers.last { $0 <= box.minX - inset } ?? 0)
        }
        return (dividers.first { $0 >= box.maxX + inset } ?? width) - box.maxX
    }

    private func nearPaneEdge(_ box: CGRect, rightward: Bool) -> Bool {
        margin(box, rightward: rightward) <= max(box.width, box.height) * 1.65
    }

    private func isSquare(_ box: CGRect) -> Bool {
        abs(box.width - box.height) < max(box.width, box.height) * 0.18
    }

    private func clipped(_ box: CGRect, rightward: Bool) -> Bool {
        box.width < box.height && box.width >= box.height * 0.12
            && margin(box, rightward: rightward) <= box.height * 0.08
    }

    private func sameColumn(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.midX - b.midX) < b.width * 0.12 && abs(a.width - b.width) < b.width * 0.15
            && abs(a.height - b.height) < b.height * 0.15
    }

    private func hasPreview(below name: CGRect, in lines: [CGRect], beside box: CGRect) -> Bool {
        let side = box.height
        return name.midY < box.minY + side * 0.35 && lines.contains { preview in
            preview.minY > name.maxY && abs(preview.minX - name.minX) < side * 0.25
                && (0.6...1.05).contains((preview.midY - box.minY) / side)
        }
    }

    private func hasNameAndPreview(_ lines: [CGRect], beside box: CGRect) -> Bool {
        lines.contains { hasPreview(below: $0, in: lines, beside: box) }
    }

    private func hasRowLabels(beside box: CGRect) -> Bool {
        if hasNameAndPreview(nearbyLabels(beside: box, rightward: true), beside: box) { return true }
        // A grid of icons can imitate both a portrait and the adjacent glyphs.
        // Without OCR, require an independent portrait-sized peer in the column.
        let peer = components.contains { sameColumn($0, box) && abs($0.midY - box.midY) > box.height }
        return peer && hasTwoGlyphRows(beside: box)
    }

    // A selected row starts at the pane edge with a small inset. A received
    // file card leaves space for the sender before its icon and two labels.
    private func isRowHighlight(_ frame: CGRect, around box: CGRect) -> Bool {
        guard margin(frame, rightward: true, ignoringOutline: true) < box.height * 0.6,
              frame.width > frame.height * 2.5, frame.height < box.height * 2,
              box.minX - frame.minX < box.height * 0.6, abs(frame.midY - box.midY) < box.height * 0.25,
              hasRowLabels(beside: box) else { return false }
        // On a shallow crop the sender's own outline can look like a divider.
        return !components.contains { sender in
            let rightward = sender.midX < frame.midX
            return sender.height >= box.height * 0.6 && abs(sender.minY - frame.minY) < box.height * 0.6
                && (isSquare(sender) || clipped(sender, rightward: rightward))
                && (0...box.height * 0.8).contains(gap(from: sender, to: frame, rightward: rightward))
        }
    }

    // A group portrait can be a grid of separate images. The lower-right
    // tile survives both a crop on the left and a badge on the upper right.
    private func groupPortraits(minimum: CGFloat) -> [CGRect] {
        let parts = components.filter {
            $0.height >= minimum / 5 && $0.height <= width / 8 && $0.width <= width / 8
                && margin($0, rightward: true) < $0.height * 6
        }
        guard (4..<450).contains(parts.count) else { return [] }
        var groups = [CGRect]()
        for tile in parts where isSquare(tile) && !groups.contains(where: { $0.contains(tile) }) {
            let tolerance = tile.width * 0.25
            guard let above = parts.first(where: {
                abs($0.minX - tile.minX) <= tolerance && (0.9...1.6).contains((tile.maxY - $0.maxY) / tile.height)
            }) else { continue }
            let step = tile.maxY - above.maxY
            let edge = dividers.last { $0 < tile.minX - tolerance } ?? 0
            for count in [3, 2] {
                let side = step * CGFloat(count - 1) + tile.width
                let left = max(edge, tile.maxX - side)
                let frame = CGRect(x: left, y: tile.maxY - side, width: tile.maxX - left, height: side)
                // Two consecutive senders also form a column. Require visible
                // tiles in at least two columns even if the first is clipped.
                guard side >= minimum, frame.width > step + tolerance,
                      nearPaneEdge(frame, rightward: true) else { continue }
                let complete = (0..<(count * count)).allSatisfy { index in
                    let cell = tile.offsetBy(dx: -CGFloat(index % count) * step, dy: -CGFloat(index / count) * step)
                    if cell.maxX <= edge + tolerance { return true }
                    return parts.contains { part in
                        guard abs(part.minX - max(edge, cell.minX)) <= tolerance,
                              abs(part.maxY - cell.maxY) <= tolerance else { return false }
                        // A badge can extend only the top-right tile up and to the right.
                        let badge = index == count * (count - 1) ? side * 0.4 : tolerance
                        return (-tolerance...badge).contains(part.maxX - cell.maxX)
                            && (-tolerance...badge).contains(cell.minY - part.minY)
                    }
                }
                if complete && hasRowLabels(beside: frame) { groups.append(frame); break }
            }
        }
        return groups
    }

    // In a one-row crop the outlines of the avatar and the bubble can also
    // span most of the image height. Only an edge in the gap separates panes.
    private func separated(_ a: CGRect, _ b: CGRect) -> Bool {
        let left = min(a.maxX, b.maxX), right = max(a.minX, b.minX)
        return dividers.contains { $0 > left && $0 < right }
    }

    private func gap(from avatar: CGRect, to item: CGRect, rightward: Bool) -> CGFloat {
        let distance = rightward ? item.minX - avatar.maxX : avatar.minX - item.maxX
        return distance > 0 && separated(avatar, item) ? .infinity : distance
    }

    // Times help locate a short bubble but alone cannot identify a sender.
    private func nearbyLabels(beside box: CGRect, rightward: Bool, from items: [CGRect]? = nil) -> [CGRect] {
        let side = max(box.width, box.height)
        let nearby = (items ?? lines).filter {
            // The next message's text cannot identify an earlier sticker.
            $0.minY < box.maxY && $0.midY >= box.minY - side * 0.16
                && $0.height < side * 0.74 && $0.height > side * 0.16
                && (0...side * 1.25).contains(gap(from: box, to: $0, rightward: rightward))
        }
        // A clock-shaped nickname is still the title if it starts the row
        // directly above its preview. A trailing timestamp has no such row.
        return nearby.filter { line in
            guard times.contains(line) else { return true }
            guard rightward, line.minX - box.maxX < side * 0.7, line.midY < box.minY + side * 0.35
            else { return false }
            return hasPreview(below: line, in: nearby, beside: box) || times.contains {
                $0.minX > line.maxX && abs($0.midY - line.midY) < side * 0.2 && !separated(line, $0)
            }
        }
    }

    private func hasTwoGlyphRows(beside box: CGRect) -> Bool {
        let glyphs = nearbyLabels(beside: box, rightward: true, from: components)
        let upper = glyphs.filter { $0.midY < box.minY + box.height * 0.35 }.reduce(CGRect.null) { $0.union($1) }
        let lower = glyphs.filter { $0.midY > box.minY + box.height * 0.6 }.reduce(CGRect.null) { $0.union($1) }
        return upper.width > box.height * 0.3 && lower.width > box.height * 0.45
            && hasNameAndPreview([upper, lower], beside: box)
    }

    private static let shortReplyOffset: ClosedRange<CGFloat> = 0.03...0.22

    private func insetMarkArea(_ box: CGRect) -> CGRect {
        box.insetBy(dx: box.width * 0.22, dy: box.height * 0.22)
    }

    // A short reply can be as square as the avatar. Look for the outer tile
    // first, before an adjacent timestamp or another reply can confirm a column.
    private func isShortMessage(_ box: CGRect, beside avatar: CGRect, requireClock: Bool = false) -> Bool {
        let side = avatar.height
        let rightward = box.midX > avatar.midX
        let offset = (box.minY - avatar.minY) / side
        guard (0...side * 0.8).contains(gap(from: avatar, to: box, rightward: rightward)),
              (0.78...1.25).contains(box.height / side),
              (-0.2...0.95).contains(offset) else { return false }
        // A very faint pane border can disappear, but a trailing clock still
        // distinguishes the reply from an avatar containing initials.
        if times.contains(where: {
            (0...side * 0.5).contains(gap(from: box, to: $0, rightward: rightward))
                && (box.midY...box.maxY).contains($0.midY) && $0.height < side * 0.55
        }) { return true }
        guard !requireClock, nearPaneEdge(avatar, rightward: rightward) else { return false }
        // On a tight crop both outlines can look like pane edges, and both
        // tiles can contain text. Only the one nearer the outer edge is an avatar.
        if nearPaneEdge(box, rightward: !rightward) {
            guard margin(avatar, rightward: rightward, ignoringOutline: true)
                < margin(box, rightward: !rightward, ignoringOutline: true) else { return false }
        }
        if lines.contains(where: { line in
            let beyond = rightward ? line.minX - box.maxX : box.minX - line.maxX
            return box.contains(CGPoint(x: line.midX, y: line.midY))
                || ((0...side * 0.5).contains(beyond) && (box.midY...box.maxY).contains(line.midY))
        }) { return true }
        // Vision can skip a lone glyph or emoji. Require a small, inset mark
        // and the usual downward offset, not merely two adjacent squares.
        let center = insetMarkArea(box)
        return Self.shortReplyOffset.contains(offset) && components.contains { center.contains($0) }
    }

    // OCR may read a portrait as a large glyph or join it to a one-character
    // reply. Keep both contours for classification only when a separate clock
    // confirms which one is the reply and the other is at the pane edge.
    private func inTimedPair(_ box: CGRect) -> Bool {
        guard isSquare(box), times.contains(where: { abs($0.midY - box.midY) < box.height }) else { return false }
        func matches(_ avatar: CGRect, _ reply: CGRect) -> Bool {
            isSquare(avatar) && nearPaneEdge(avatar, rightward: reply.midX > avatar.midX)
                && reply.width >= avatar.height * 0.75
                && isShortMessage(reply, beside: avatar, requireClock: true)
                // Two glyphs fully inside one text observation are still text,
                // even when a small timestamp follows them.
                && !lines.contains {
                    let tolerance = avatar.height * 0.08
                    return $0.insetBy(dx: -tolerance, dy: -tolerance).contains(avatar.union(reply))
                }
        }
        return components.contains { matches(box, $0) || matches($0, box) }
    }

    private func isAlignedReply(_ reply: CGRect, beside box: CGRect, rightward: Bool) -> Bool {
        let side = box.height
        return reply.width > side * 1.22 && (0.78...1.25).contains(reply.height / side)
            && abs(reply.midY - box.midY) < side * 0.25
            && (0...side * 0.8).contains(gap(from: box, to: reply, rightward: rightward))
    }

    private func inMessageRow(_ item: CGRect, beside box: CGRect, side: CGFloat) -> Bool {
        item.height >= side * 0.68
            && (item.minY >= box.minY - side * 0.22
                || (item.width > side * 1.8 && abs(item.maxY - box.maxY) < side * 0.18))
            && item.minY <= box.minY + side * 0.95
    }

    private func isBubble(_ item: CGRect, side: CGFloat, distance: CGFloat, shortMessages: [CGRect] = []) -> Bool {
        // A transparent sticker can leave space before the first visible pixels.
        (0...side * 0.8).contains(distance)
            && (item.width > side * 1.22 || item.height > side * 1.25 || shortMessages.contains(item))
    }

    private func isRecognizedGlyph(_ box: CGRect) -> Bool {
        let center = CGPoint(x: box.midX, y: box.midY)
        return lines.contains { $0.contains(center) && $0.height >= box.height * 0.72 }
            && !inTimedPair(box)
    }

    func isWideReply(_ bubble: CGRect, among wide: [CGRect]) -> Bool {
        // Other wide frames may enclose the whole row, never just the message.
        let interior = bubble.insetBy(dx: bubble.height * 0.04, dy: 0)
        guard let sender = components.first(where: {
            isSquare($0) && isAlignedReply(bubble, beside: $0, rightward: $0.midX < bubble.midX)
        }), wide.allSatisfy({ $0 == bubble || $0.contains(sender.union(bubble)) }),
           !dividers.contains(where: { $0 > interior.minX && $0 < interior.maxX }) else { return false }

        // The two ends of a search field can be far apart even when its center is blank.
        let contents = components.filter(bubble.contains)
        let text = contents.filter { $0.height > bubble.height * 0.22 }
        let ink = text.reduce(CGRect.null) { $0.union($1) }
        let middle = bubble.insetBy(dx: bubble.width / 3, dy: 0)
        guard text.count > 1, ink.height < bubble.height * 0.5, ink.width > bubble.width * 0.6,
              abs(ink.midY - bubble.midY) < bubble.height * 0.24,
              text.contains(where: middle.intersects),
              text.reduce(0, { $0 + $1.width }) > bubble.width * 0.2 else { return false }

        // A small row inside a window can be as short as the surrounding
        // glyphs. A square letter alone isn't a sender: its neighbor must
        // contain its own ink, separately from the outline.
        let tiles = contents.filter {
            isSquare($0) && max($0.width, $0.height) >= minimumPortrait && !isRecognizedGlyph($0)
        }
        guard !tiles.isEmpty else { return true }
        return !contents.contains { reply in
            guard tiles.contains(where: { tile in
                let side = max(tile.width, tile.height)
                let rightward = tile.midX < reply.midX
                guard inMessageRow(reply, beside: tile, side: side) else { return false }
                return isBubble(reply, side: side, distance: gap(from: tile, to: reply, rightward: rightward))
                    || (isSquare(reply) && isShortMessage(reply, beside: tile))
            }) else { return false }
            // OCR can inset a word's own bounds by a pixel. Only an
            // independent contour distinguishes text inside a bubble.
            let inside = reply.insetBy(dx: 1, dy: 1)
            return contents.contains(where: inside.contains)
        }
    }

    private func isEmbedded(_ box: CGRect) -> Bool {
        components.contains { $0 != box && $0.contains(box) }
    }

    // A narrow crop can cut off the clock and leave more window shadow than
    // chat padding. Require an edge-clipped portrait and text inside its bubble.
    private func hasOutgoingReply(beside box: CGRect) -> Bool {
        guard isSquare(box), clipped(box, rightward: false), !isEmbedded(box),
              !times.contains(where: { $0.intersects(box) }) else { return false }
        // Initials can sit inside the portrait. A wider label suggests a control.
        let center = insetMarkArea(box)
        // A short crop can promote the bubble's own edge to a divider.
        // Use the bubble outline to check the gap between the two tiles.
        let labels = lines.filter {
            (box.minY..<box.maxY).contains($0.minY)
                && $0.height > box.height * 0.16 && $0.height < box.height * 0.55
                && (0...box.height * 1.25).contains(box.minX - $0.maxX) && !times.contains($0)
        }
        guard !labels.isEmpty, !lines.contains(where: { $0.intersects(box) && !center.contains($0) })
        else { return false }
        return components.contains { reply in
            guard isAlignedReply(reply, beside: box, rightward: false),
                  Self.shortReplyOffset.contains((reply.minY - box.minY) / box.height),
                  Self.shortReplyOffset.contains((reply.midY - box.midY) / box.height),
                  // A badge can raise the top of an otherwise level button.
                  abs(reply.maxY - box.maxY) >= box.height * Self.shortReplyOffset.lowerBound,
                  !isEmbedded(reply) else { return false }
            let text = insetMarkArea(reply)
            return labels.contains { line in
                reply.contains(line) && text.contains(CGPoint(x: line.midX, y: line.midY))
                    && !dividers.contains { $0 > line.maxX && $0 < reply.maxX - box.height * 0.04 }
            }
        }
    }

    // In a compact chat Vision can join an entire reply and the portrait
    // into one observation. Require separate, aligned contours for both.
    private func mergedReply(beside box: CGRect) -> Bool {
        let side = box.height
        let center = CGPoint(x: box.midX, y: box.midY)
        guard let line = lines.first(where: { $0.contains(center) && $0.height >= side * 0.72 }),
              !isEmbedded(box) else { return false }
        return components.contains {
            let rightward = $0.midX > box.midX
            return isAlignedReply($0, beside: box, rightward: rightward)
                && nearPaneEdge(box, rightward: rightward)
                && line.contains(CGPoint(x: $0.midX, y: $0.midY))
        }
    }

    // OCR may pick up only one line of a file description. Join vertically
    // overlapping glyphs before measuring a row, ignoring isolated strokes.
    private func fitsSingleTextRow(in bubble: CGRect, side: CGFloat) -> Bool {
        let glyphs = components.filter {
            $0 != bubble && bubble.contains($0) && $0.height > side * 0.1
        }.sorted { $0.minY < $1.minY }
        var rows = [CGRect]()
        var bottom = -CGFloat.infinity
        for glyph in glyphs {
            // All glyphs in a row must overlap at a common height. A tall
            // stroke in the gap must not join two separate lines.
            if let last = rows.last, glyph.minY < bottom {
                rows[rows.count - 1] = last.union(glyph)
                bottom = min(bottom, glyph.maxY)
            } else {
                rows.append(glyph)
                bottom = glyph.maxY
            }
        }
        let words = rows.filter { $0.width > side * 0.5 }
        guard words.count <= 1 else { return false }
        let text = lines.filter { $0.intersects(bubble) } + words
        let top = text.map(\.minY).max() ?? 0
        // The crop may leave no text. Otherwise keep it clear of the sides and bottom.
        return text.allSatisfy {
            $0.maxY > top && bubble.insetBy(dx: side * 0.1, dy: 0).contains($0)
                && bubble.maxY - $0.maxY > side * 0.1
        }
    }

    // A top crop can remove every complete portrait on this side. Require
    // a matching sender across the same pane and a separately clipped bubble.
    private func isClippedSender(_ part: CGRect, opposite senders: [(box: CGRect, rightward: Bool)]) -> Bool {
        let side = part.width
        // Leave room for the final mask padding, including at low resolution.
        let clearance = max(4, side * 0.12)
        let area = part.insetBy(dx: -clearance, dy: -clearance)
        guard !senders.isEmpty, (0.35...0.80).contains(part.height / side),
              !components.contains(where: { !part.contains($0) && area.intersects($0) }),
              !lines.contains(where: { $0.intersects(area) }),
              !times.contains(where: { $0.intersects(area) }) else { return false }
        for rightward in [true, false] where margin(part, rightward: rightward, ignoringOutline: true) < side * 0.5 {
            guard let bubble = components.first(where: {
                $0.minY == 0 && $0.width > side * 1.8
                    && (0.03...0.18).contains(($0.height - part.height) / side)
                    && (clearance...side * 0.5).contains(gap(from: part, to: $0, rightward: rightward))
            }), !isEmbedded(bubble), !times.contains(where: { $0.intersects(bubble) }),
               fitsSingleTextRow(in: bubble, side: side) else { continue }
            if senders.contains(where: { sender in
                let peer = sender.box
                guard sender.rightward != rightward, isSquare(peer),
                      abs(peer.width - side) < side * 0.15, abs(peer.height - side) < side * 0.15,
                      peer.minY > bubble.maxY, margin(peer, rightward: !rightward) <= side,
                      gap(from: bubble, to: peer, rightward: rightward) > side * 0.5 else { return false }
                // In this multi-row crop a divider can touch a tile's inner edge.
                let between = rightward ? part.maxX...peer.minX : peer.maxX...part.minX
                return !dividers.contains(where: between.contains)
            }) { return true }
        }
        return false
    }

    // Small, faint and emoji-only labels may have no OCR result. Follow adjacent
    // glyphs in the name row, stopping before a timestamp or a separate pane.
    private func extendName(_ label: CGRect, beside box: CGRect, rightward: Bool, bottom: CGFloat,
                            croppedAt limit: CGFloat? = nil) -> CGRect {
        let side = max(box.width, box.height)
        func distance(_ item: CGRect) -> CGFloat { gap(from: box, to: item, rightward: rightward) }
        let glyphs = components.filter { item in
            // Downsampling a pale message may leave a thin rim, not text.
            guard item.minY >= box.minY - side * 0.15, item.maxY <= bottom, item.height >= side * 0.09,
                  (0..<side * 7).contains(distance(item)), !times.contains(where: { $0.intersects(item) })
            else { return false }
            if let limit { return item.minY == 0 && item.width <= side * 2 && item.maxX < limit }
            return item.height >= side * 0.18 || item.width <= item.height * 6
        }.sorted { distance($0) < distance($1) }
        var name = label
        for glyph in glyphs {
            // A crop can leave only a small stroke of a character. A
            // separate word-sized fragment needs a much closer neighbour.
            let space = limit != nil && glyph.width > side ? side * 0.20 : side * 0.48
            let reach = name.isNull ? side * 0.65 : distance(name) + name.width + space
            if distance(glyph) > reach { break }
            name = name.union(glyph)
        }
        return name
    }

    // Compare like with like. An OCR box includes padding that the contour
    // doesn't, so a missing contour in one row must affect both measurements.
    private func rowHeights(_ first: CGRect, _ second: CGRect, side: CGFloat) -> (CGFloat, CGFloat) {
        func ink(_ line: CGRect) -> CGRect {
            components.filter {
                $0.height <= side * 0.6 && line.contains(CGPoint(x: $0.midX, y: $0.midY))
            }.reduce(CGRect.null) { $0.union($1) }
        }
        let top = ink(first), bottom = ink(second)
        if top.height < side * 0.15 || bottom.height < side * 0.15 { return (first.height, second.height) }
        return (top.height, bottom.height)
    }

    // Two ordinary messages can have identical line breaks. Only use a
    // neighboring bubble as evidence if its own heading is smaller than its body.
    private func hasLabeledPeer(_ name: CGRect, in bubble: CGRect, side: CGFloat) -> Bool {
        for frame in components where abs(frame.minX - bubble.minX) < side * 0.15
            && abs(frame.minY - bubble.minY) > side && frame.height > side * 1.2 && frame.width > side * 1.8 {
            guard let other = lines.first(where: {
                abs(name.minX - $0.minX) < side * 0.15 && abs(name.height - $0.height) < side * 0.15
                    && frame.contains(CGPoint(x: $0.midX, y: $0.midY))
                    && abs(($0.midY - frame.minY) - (name.midY - bubble.minY)) < side * 0.15
            }), let body = lines.first(where: {
                $0.height < side * 0.7 && $0.minY > other.maxY && abs(other.minX - $0.minX) < side * 0.2
                    && (0.5...0.95).contains(($0.midY - other.midY) / side)
                    && frame.contains(CGPoint(x: $0.midX, y: $0.midY))
            }) else { continue }
            let (top, bottom) = rowHeights(other, body, side: side)
            if other.height < body.height * 0.9 || top < bottom * 0.95 { return true }
        }
        return false
    }

    // Telegram can align a group portrait to the bottom of a tall bubble.
    // Look for a separate heading at its top. Wrapped body lines are usually
    // the same size and closer together than the header and the first line.
    private func bubbleName(_ bubble: CGRect, beside avatar: CGRect) -> CGRect? {
        let side = avatar.height
        let limit = bubble.minY + side * 0.58
        let text = lines.filter {
            bubble.contains(CGPoint(x: $0.midX, y: $0.midY))
                && $0.minX < bubble.minX + side * 0.75 && $0.height < side * 0.7
        }
        let title = text.filter { $0.midY < limit && $0.maxY <= limit + side * 0.06 }
            .reduce(CGRect.null) { $0.union($1) }
        let anchor = CGRect(x: bubble.minX - side, y: bubble.minY, width: side, height: side)
        let name = extendName(title, beside: anchor, rightward: true, bottom: limit)
        guard !name.isNull else { return nil }
        if let body = text.filter({ $0.midY > limit }).min(by: { $0.midY < $1.midY }) {
            let spacing = body.midY - name.midY
            // OCR pads small glyphs unevenly. A short first line alone is
            // ambiguous, so check the separation relative to the printed rows.
            let (headingInk, bodyInk) = rowHeights(name, body, side: side)
            let smaller = name.height < body.height * 0.9 && spacing > body.height
            guard smaller || (spacing > side * 0.56 && bubble.maxX - name.maxX > side * 0.6
                // Emoji may be taller than the body font. Cap their contribution
                // only when another bubble independently confirms the heading.
                && spacing > (min(headingInk, bodyInk) + bodyInk) * 0.77
                && (headingInk < bodyInk * 0.95 || hasLabeledPeer(name, in: bubble, side: side))) else { return nil }
        } else {
            // An unreadable short reply can still leave a distinct second row.
            guard components.contains(where: {
                bubble.contains($0) && $0.minX < bubble.minX + side * 0.75
                    && $0.minY > name.maxY + side * 0.15 && $0.height >= side * 0.2
            }) else { return nil }
        }
        return name
    }

    private func rowName(_ labels: [CGRect], beside box: CGRect, rightward: Bool,
                         bubble: CGRect?, includeGlyphs: Bool) -> CGRect? {
        let side = max(box.width, box.height)
        if let bubble, bubble.minY < box.minY + side * 0.32 {
            // Level bubbles contain the message itself, not an external nickname.
            guard rightward, bubble.minY < box.minY - side * 0.22 else { return nil }
            return bubbleName(bubble, beside: box)
        }
        // When a pale bubble has no outline, the first strokes of its body
        // can otherwise get attached to the sender's name.
        let bodyTop = labels.filter { $0.midY >= box.minY + side * 0.35 }.map(\.minY).min()
        let bottom = min(bubble?.minY ?? box.maxY, box.minY + side * 0.59, bodyTop ?? box.maxY)
        var name = labels.filter {
            $0.midY < box.minY + side * 0.35 && $0.maxY <= bottom + side * 0.06
        }.reduce(CGRect.null) { $0.union($1) }
        if includeGlyphs { name = extendName(name, beside: box, rightward: rightward, bottom: bottom) }
        return name.isNull ? nil : name
    }

    // A crop can remove the entire column of contact pictures. Require a
    // separate conversation pane and repeated title/preview/clock triples.
    private func croppedContactNames(before edge: CGFloat) -> [CGRect] {
        guard edge > 0, times.count >= 2 else { return [] }
        let labels = lines.filter { $0.maxX < edge && $0.minX < $0.height * 1.5 }
        let names = labels.filter { name in
            let h = name.height
            return times.contains {
                $0.minX > name.maxX && abs($0.midY - name.midY) < h * 0.45
                    && (0...h * 1.6).contains(edge - $0.maxX)
            } && labels.contains {
                abs($0.minX - name.minX) < h * 0.4 && $0.minY >= name.maxY
                    && $0.midY - name.midY < h * 2.4
            }
        }
        return names.count >= 2 ? names : []
    }

    /// In the navigation rail the account picture is above a stack of smaller icons
    /// and immediately to the left of a column of conversation thumbnails.
    private func isProfile(_ box: CGRect, among squares: [CGRect]) -> Bool {
        let side = box.width
        guard isSquare(box), box.midX < width * 0.25,
              margin(box, rightward: true) < side else { return false }
        let icons = squares.filter {
            abs($0.midX - box.midX) < side * 0.23 && (0.3...0.72).contains($0.width / side)
                && (1...7).contains(($0.midY - box.midY) / side)
        }
        guard icons.count >= 2 else { return false }
        let thumbnails = squares.filter {
            (1.1...2.5).contains(($0.midX - box.midX) / side)
                && (0.78...1.35).contains($0.width / side) && $0.midY > box.midY
        }
        guard let first = thumbnails.min(by: { $0.minY < $1.minY }) else { return false }
        return thumbnails.contains {
            abs($0.midX - first.midX) < side * 0.25 && $0.midY - first.midY > side
        }
    }

    private func isContactClock(_ clock: CGRect, beside name: CGRect, edge: CGFloat) -> Bool {
        (0...name.height * 1.6).contains(edge - clock.maxX)
            && abs(clock.midY - name.midY) < name.height * 0.35
            && (0.6...1.05).contains(clock.height / name.height)
            && (2...4.5).contains(clock.width / clock.height)
    }

    // When a crop only keeps the bottoms of the first few glyphs, use
    // the preview baselines of intact rows to locate the missing text.
    private func projectedTime(in clocks: [CGRect], name: CGRect, shift: CGFloat, edge: CGFloat) -> CGRect? {
        let tolerance = name.height * 0.15
        // A preview can extend beneath the clock. A time suffix separated
        // from its OCR line is available only in times.
        for clock in clocks where clock.minX > name.maxX {
            guard isContactClock(clock, beside: name, edge: edge),
                  clock.minY < shift, clock.maxY - shift > tolerance else { continue }
            func aligned(_ mark: CGRect) -> Bool {
                abs(mark.midX - clock.midX) < tolerance && abs(mark.width - clock.width) < tolerance
            }
            // Without a recognized time, require the pane edge and the
            // matching outline on the intact row as independent evidence.
            guard times.contains(clock) || (edge < width && components.contains(where: {
                aligned($0) && abs($0.midY - clock.midY) < tolerance && abs($0.height - clock.height) < tolerance
            })) else { continue }
            // The clipped digits can leave separate strokes at the top edge.
            var stamp = CGRect.null
            for piece in components where piece.minY == 0 && piece.minX >= clock.minX - tolerance
                && piece.maxX <= clock.maxX + tolerance {
                stamp = stamp.union(piece)
            }
            if !stamp.isNull, aligned(stamp), abs(stamp.maxY - (clock.maxY - shift)) < tolerance {
                return stamp
            }
        }
        return nil
    }

    private func matchesCroppedContact(_ part: CGRect, peer: CGRect) -> Bool {
        (0.50...0.85).contains(part.height / peer.height)
            && abs(peer.midX - part.midX) < peer.width * 0.12
            && abs(peer.width - part.width) < peer.width * 0.15
    }

    // A time can share an OCR box with the name. Require a gap in the
    // actual ink and either a recognized clock or a matching mark directly
    // above it. A long name can reach the same edge of the pane.
    private func bottomLabel(_ line: CGRect, beside part: CGRect, peers: [CGRect],
                             edge: CGFloat) -> (name: CGRect, nicknameSuffix: CGRect?) {
        let tolerance = line.height * 0.15
        guard edge - line.maxX < line.height * 1.6 else { return (line, nil) }
        let known = times.first {
            abs($0.maxX - line.maxX) < tolerance && isContactClock($0, beside: line, edge: edge)
        }
        let pieces = components.filter { line.contains(CGPoint(x: $0.midX, y: $0.midY)) }
        // A recognized suffix gives a right boundary even when the name
        // contains a large internal space or ends close to the clock.
        let ink: CGRect
        if let known {
            ink = pieces.filter { $0.midX < known.minX }.reduce(.null) { $0.union($1) }
        } else {
            ink = extendName(.null, beside: part, rightward: true, bottom: line.maxY + tolerance)
        }
        guard !ink.isNull, abs(ink.minX - line.minX) < tolerance else { return (line, nil) }
        let mark = pieces.filter { $0.minX > ink.maxX }.reduce(CGRect.null) { $0.union($1) }
        guard !mark.isNull, abs(mark.maxX - line.maxX) < tolerance,
              isContactClock(mark, beside: line, edge: edge) else { return (line, nil) }
        func matches(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.midX - b.midX) < tolerance && abs(a.midY - b.midY) < tolerance
                && abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
        }
        func confirmedByPeers() -> Bool {
            var aligned: CGRect?
            for peer in peers {
                let above = mark.offsetBy(dx: 0, dy: peer.minY - part.minY)
                if times.contains(where: { matches($0, above) }) { return true }
                // A one-digit hour changes the width. Require two distinct
                // recognized times aligned to the same right edge in that case.
                if let clock = times.first(where: {
                    abs($0.midY - above.midY) < tolerance && abs($0.maxX - above.maxX) < tolerance
                        && abs($0.height - above.height) < tolerance && abs($0.width - above.width) < above.height * 0.8
                }) {
                    if let aligned, !clock.intersects(aligned) { return true }
                    aligned = clock
                }
                // A word box can cover the last digits of a long nickname.
                // Keep the gap in the contour check even if OCR split the word.
                let band = above.union(above.offsetBy(dx: -line.height, dy: 0))
                let digits = components.lazy.filter { band.intersects($0) }.reduce(CGRect.null) { $0.union($1) }
                if !digits.isNull && matches(digits, above) { return true }
                if (digits.isNull || digits.minX >= above.minX - tolerance),
                   lines.contains(where: { matches($0, above) }) { return true }
            }
            return false
        }
        // A time-shaped suffix in the same font can be part of the name.
        // Only an independent clock above can justify splitting it off.
        let exact = known.map { matches($0, mark) } ?? false
        let smaller = ink.height > mark.height * 1.15
        let gap = known == nil ? line.height : line.height * 0.2
        guard mark.minX > ink.maxX + gap, (exact && smaller) || confirmedByPeers() else {
            return (line, smaller ? nil : known)
        }
        return (CGRect(x: line.minX, y: line.minY, width: ink.maxX - line.minX, height: line.height), nil)
    }

    // A bottom crop can leave the name intact but shorten the portrait
    // enough to put the name below its title band. Use two complete rows
    // to confirm the first label's position within this contact pane.
    private func bottomContactName(beside part: CGRect, contacts: [CGRect]) -> CGRect? {
        let edge = part.maxX + margin(part, rightward: false, ignoringOutline: true)
        guard edge < width, contacts.count >= 2 else { return nil }
        let labels = nearbyLabels(beside: part, rightward: true)
        // OCR can return a cropped preview first, slightly to the left.
        guard let top = labels.map(\.midY).min(),
              let line = labels.filter({ $0.minY <= top && top < $0.maxY }).min(by: { $0.minX < $1.minX }),
              line.minY >= part.minY, line.maxY <= part.maxY, line.maxX < edge else { return nil }
        let peers = contacts.filter { peer in
            guard peer.maxY < part.minY, matchesCroppedContact(part, peer: peer) else { return false }
            let labels = nearbyLabels(beside: peer, rightward: true)
            return labels.contains {
                abs($0.minX - line.minX) < peer.height * 0.15
                    && abs(($0.midY - peer.minY) - (line.midY - part.minY)) < $0.height * 0.2
                    && abs($0.height - line.height) < $0.height * 0.2
                    && hasPreview(below: $0, in: labels, beside: peer)
            }
        }
        guard let first = peers.first, peers.contains(where: { !first.intersects($0) }) else { return nil }
        let (name, suffix) = bottomLabel(line, beside: part, peers: peers, edge: edge)
        // Allow for the final mask padding next to a preview or another label.
        let clearance = max(3, name.height * 0.2)
        let area = name.insetBy(dx: -clearance, dy: -clearance).integral
        guard area.maxX < edge, !times.contains(where: { $0 != suffix && area.intersects($0) }),
              !lines.contains(where: { $0 != line && area.intersects($0) }),
              !components.contains(where: { $0.height > name.height * 1.15 && $0.contains(name) })
        else { return nil }
        return name
    }

    private func firstContactName(beside top: CGRect, contacts: [CGRect]) -> CGRect? {
        let side = top.height
        guard let preview = nearbyLabels(beside: top, rightward: true).first(where: {
            $0.midY >= side * 0.6 && $0.maxY <= top.maxY + side * 0.05
        }) else { return nil }
        let edge = top.maxX + margin(top, rightward: false, ignoringOutline: true)
        guard preview.maxX < edge else { return nil }
        let clocks = times + lines
        var limit = edge
        var rows: [(peer: CGRect, bottom: CGFloat, tolerance: CGFloat, clock: Bool)] = []
        for peer in contacts {
            guard peer.minY > top.maxY, matchesCroppedContact(top, peer: peer) else { continue }
            let labels = nearbyLabels(beside: peer, rightward: true)
            guard let name = labels.first(where: {
                abs($0.minX - preview.minX) < peer.height * 0.15 && hasPreview(below: $0, in: labels, beside: peer)
            }), let body = labels.first(where: {
                $0.minY > name.maxY && abs($0.minX - preview.minX) < name.height * 0.3
                    && abs($0.height - preview.height) < name.height * 0.2
            }) else { continue }
            let shift = body.midY - preview.midY
            guard name.minY < shift else { continue }
            let clock = projectedTime(in: clocks, name: name, shift: shift, edge: edge)
            if let clock { limit = min(limit, clock.minX) }
            rows.append((peer, name.maxY - shift, name.height * 0.15, clock != nil))
        }
        // Separate the clock before measuring the remaining name. Otherwise
        // the taller time fragment can make unrelated strokes look aligned.
        guard !rows.isEmpty else { return nil }
        let bottom = min(preview.minY - side * 0.12, side * 0.25)
        let ink = extendName(.null, beside: top, rightward: true, bottom: bottom, croppedAt: limit)
        guard !ink.isNull, abs(ink.minX - preview.minX) < side * 0.2 else { return nil }
        let matches = rows.filter { abs($0.bottom - ink.maxY) < $0.tolerance }
        // One complete row is enough only if both time marks line up.
        guard let first = matches.first,
              matches.contains(where: { $0.clock || !first.peer.intersects($0.peer) }),
              !times.contains(where: { $0.intersects(ink.insetBy(dx: -side * 0.10, dy: -side * 0.05)) }),
              !components.contains(where: { $0.height > ink.height && $0.contains(ink) }) else { return nil }
        let pieces = components.filter { $0.minY == 0 && $0.height >= side * 0.12 && ink.contains($0) }
        guard let glyph = pieces.first(where: { $0.width <= $0.height * 6 }),
              pieces.contains(where: { abs($0.midX - glyph.midX) > max($0.width, glyph.width) * 0.5 }) else { return nil }
        let start = min(preview.minX, ink.minX)
        return CGRect(x: start, y: 0, width: ink.maxX - start, height: ink.height)
    }

    // An outgoing short reply can look like a lettered portrait. Require
    // a separate incoming sender in this same pane and no independent
    // confirmation of this candidate as a portrait.
    private func isReadReply(_ box: CGRect, senders: [CGRect]) -> Bool {
        let side = box.height
        let edge = margin(box, rightward: false)
        let inset = width - box.maxX - edge
        guard box.width > side * 1.12, (0.08...1.25).contains(edge / side),
              box.minY > inset + side * 0.12, box.maxY < (height ?? .infinity) - inset - side * 0.12,
              !senders.contains(where: { sameColumn($0, box) }),
              senders.contains(where: {
                  $0.maxX + side * 2 < box.minX && !separated($0, box)
                      && nearPaneEdge($0, rightward: true) && (0.8...1.15).contains($0.height / side)
              }) else { return false }
        let nearby = nearbyLabels(beside: box, rightward: false)
        guard nearby.count == 1, let label = nearby.first, receipts.contains(label),
              nearbyLabels(beside: box, rightward: true).isEmpty,
              (0.04...0.28).contains((box.minX - label.maxX) / side),
              (0.64...0.88).contains((label.midY - box.minY) / side),
              label.maxY <= box.maxY, label.height < side * 0.34, label.width > label.height * 1.5,
              // A tiny or unrecognized nickname still identifies a portrait.
              rowName(nearby, beside: box, rightward: false, bubble: nil, includeGlyphs: true) == nil,
              components.contains(where: label.insetBy(dx: -side * 0.06, dy: -side * 0.06).contains),
              !components.contains(where: {
                  $0.height > label.height * 1.16 && $0.contains(CGPoint(x: label.midX, y: label.midY))
              }) else { return false }
        let text = lines.filter(box.intersects)
        guard text.count == 1, let body = text.first,
              box.insetBy(dx: side * 0.15, dy: side * 0.15).contains(body),
              abs(body.midY - box.midY) < side * 0.1, abs(body.midX - box.midX) < side * 0.15,
              body.height > label.height, body.height < side * 0.5, body.width > body.height,
              // nearbyLabels excludes clocks. An extra clock above the
              // receipt can still mark a labelled portrait.
              !receipts.contains(body), !times.contains(where: box.union(label).intersects) else { return false }
        // A peer can enlarge a lettered portrait to the size of a reply.
        // Keep it if any of its artwork falls outside the recognized text.
        let marks = components.filter {
            ($0.width < box.width - side * 0.03 || $0.height < side * 0.97)
                && box.contains(CGPoint(x: $0.midX, y: $0.midY))
        }
        let glyphs = body.insetBy(dx: -side * 0.08, dy: -side * 0.08)
        return !marks.isEmpty && marks.allSatisfy(glyphs.contains) && plainReply(box, label, glyphs)
    }

    private var minimumPortrait: CGFloat { max(15, width / 75) }

    func regions() -> [CGRect] {
        let minimum = minimumPortrait
        let candidates = components.filter {
            let side = max($0.width, $0.height)
            return side >= minimum && side <= width * 0.36
                && (isSquare($0) || clipped($0, rightward: true) || clipped($0, rightward: false))
        }
        // Bound the work for photographic/noisy selections.
        guard candidates.count < 450 else { return [] }
        let groups = groupPortraits(minimum: minimum)
        let portraitLimit = width * 0.24
        var squares = (candidates + groups).filter { box in
            let center = CGPoint(x: box.midX, y: box.midY)
            // A printed Chinese character or an emoji in a bubble also has a square contour.
            let recognized = isRecognizedGlyph(box)
            if recognized || max(box.width, box.height) > portraitLimit {
                // On a narrow crop an avatar can span a third of the image.
                // Vision also occasionally reads the entire picture as a glyph.
                guard nearPaneEdge(box, rightward: true) else { return false }
                let repeated = !recognized && candidates.contains {
                    sameColumn($0, box) && abs($0.midY - box.midY) > box.height
                }
                guard repeated || hasNameAndPreview(nearbyLabels(beside: box, rightward: true), beside: box)
                else { return false }
            }
            return !groups.contains { $0.height > box.height && $0.contains(center) }
                && !components.contains {
                    $0.width > box.width && $0.height > box.height && $0.contains(box)
                        && !isRowHighlight($0, around: box)
                }
        }
        let profile = squares.first { isProfile($0, among: squares) }
        // A cropped pair confirms this portrait alone. Keep it out of the
        // column, nickname and title inference below.
        var result = candidates.filter {
            $0.height > portraitLimit && !squares.contains($0) && hasOutgoingReply(beside: $0)
        }
        if let profile {
            result.append(profile)
            squares.removeAll { $0.midX <= profile.maxX }
        }
        let shortMessages = squares.filter { box in
            isSquare(box) && squares.contains { isShortMessage(box, beside: $0) }
        }
        squares.removeAll { shortMessages.contains($0) }
        var avatars = [CGRect]()
        var confirmed = [(box: CGRect, rightward: Bool)]()
        var contacts = [CGRect]()
        var unmatched = [CGRect]()
        var bottomParts = [(part: CGRect, existing: Int?)]()
        for original in squares {
            // Pale edges can disappear against the chat background. Restore the full bounds
            // from a larger peer on the same vertical axis instead of masking only its artwork.
            let peer = squares.filter {
                isSquare($0) == isSquare(original) && abs($0.midX - original.midX) < $0.width * 0.12
                    && $0.width <= original.width * 1.55
            }.max { $0.width < $1.width } ?? original
            // A top-cropped peer of the same width must not shorten a full portrait.
            let height = max(peer.height, original.height)
            let box = CGRect(x: peer.minX, y: original.midY - height / 2, width: peer.width, height: height)
            let side = max(box.width, box.height)
            let repeated = squares.contains {
                sameColumn($0, box) && abs($0.midY - box.midY) > side
            }
            // Search both directions. A left-hand avatar can be right of the screenshot
            // midpoint when capturing the entire app, including a wide conversation list.
            let row = components.filter {
                inMessageRow($0, beside: box, side: side)
                    && ($0.width >= side * 0.85 || shortMessages.contains($0))
            }
            var matched = false
            let countBeforeRow = result.count
            for rightward in [true, false] {
                // A contact next to the rail has its label on the right. OCR may
                // otherwise supply a navigation icon as a nickname on the left.
                if !rightward, let profile, box.minX - profile.maxX < side { continue }
                func distance(_ r: CGRect) -> CGFloat { gap(from: box, to: r, rightward: rightward) }
                let bubble = row.filter {
                    isBubble($0, side: side, distance: distance($0), shortMessages: shortMessages)
                }.min { distance($0) < distance($1) }
                let nearby = nearbyLabels(beside: box, rightward: rightward)
                // A single contact can sit inside a pane after the navigation
                // rail. Require both aligned lines to distinguish it from controls.
                let paneEdge = nearPaneEdge(box, rightward: rightward)
                let contactRow = rightward && paneEdge && (hasNameAndPreview(nearby, beside: box)
                    || (nearby.isEmpty && repeated && bubble == nil && hasTwoGlyphRows(beside: box)))
                if !isSquare(box) {
                    // A narrow sliver may be a frame. Require a message or two
                    // aligned text rows before treating it as a portrait.
                    let column = rightward && repeated && box.width >= side * 0.35
                    guard clipped(box, rightward: rightward),
                          bubble != nil || column || contactRow else { continue }
                }
                let outerEdge = (rightward ? box.minX : width - box.maxX) <= side * 1.65
                guard contactRow || (bubble != nil && (paneEdge || repeated || !nearby.isEmpty))
                    || (!nearby.isEmpty && (outerEdge || repeated)) else { continue }
                matched = true
                if bubble != nil { confirmed.append((box, rightward)) }
                if let name = rowName(nearby, beside: box, rightward: rightward, bubble: bubble,
                                      includeGlyphs: bubble != nil || repeated || contactRow) {
                    result.append(name)
                    if rightward && (repeated || contactRow) && bubble == nil { contacts.append(box) }
                }
            }
            if matched { avatars.append(box) } else { unmatched.append(original) }
            // The adjusted box may have borrowed a taller peer's height.
            // Only the original contour can confirm the crop.
            if matched, let imageHeight = self.height,
               abs(original.maxY - imageHeight) < 2, !confirmed.contains(where: { $0.box == box }) {
                bottomParts.append((original, result.count > countBeforeRow ? countBeforeRow : nil))
            }
        }
        guard !avatars.isEmpty else { return result }
        var senders = confirmed.map(\.box)
        for top in avatars where top.minY == 0 && !senders.contains(top) && !contacts.contains(top) {
            if let name = firstContactName(beside: top, contacts: contacts) { result.append(name) }
        }
        for (part, existing) in bottomParts {
            guard let name = bottomContactName(beside: part, contacts: contacts) else { continue }
            if let existing {
                // A one-pixel difference in the visible portrait can put
                // the unsplit OCR line back inside the regular title band.
                if result[existing].contains(name) && lines.contains(result[existing]) { result[existing] = name }
            } else {
                result.append(name)
            }
        }
        let merged = candidates.filter { box in
            !squares.contains(box) && senders.contains(where: { sameColumn($0, box) }) && mergedReply(beside: box)
        }
        avatars += merged
        senders += merged
        // Propagate a confirmed column to rows with partial OCR and to the
        // visible fragments of portraits at either end of the selection.
        func addRow(_ box: CGRect, visible: CGRect) {
            result.append(visible)
            if contacts.contains(where: { sameColumn($0, box) }),
               let name = rowName(nearbyLabels(beside: box, rightward: true), beside: box,
                                  rightward: true, bubble: nil, includeGlyphs: true) {
                result.append(name)
            }
        }
        for box in unmatched where avatars.contains(where: { sameColumn($0, box) }) {
            addRow(box, visible: box)
        }
        for part in components where part.minY == 0 || abs(part.maxY - (height ?? .infinity)) < 2 {
            guard part.height < part.width * 0.82, part.height >= part.width * 0.12 else { continue }
            guard let peer = avatars.first(where: {
                abs($0.midX - part.midX) < $0.width * 0.12 && abs($0.width - part.width) < $0.width * 0.15
                    && !$0.intersects(part)
            }) else {
                if part.minY == 0, part.width >= minimum, part.width <= portraitLimit,
                   isClippedSender(part, opposite: confirmed) {
                    result.append(part)
                }
                continue
            }
            let y = part.minY == 0 ? part.maxY - peer.height : part.minY
            addRow(CGRect(x: part.minX, y: y, width: part.width, height: peer.height), visible: part)
        }
        if senders.isEmpty && contacts.count == avatars.count { return result + avatars }
        // A contact, its search field or an outgoing message may come first.
        // Align the title to the conversation pane, independent of the list.
        let anchors = senders.isEmpty ? avatars : senders
        let side = anchors.map(\.height).sorted()[anchors.count / 2]
        let first = anchors.filter { $0.height > side * 0.7 }.min(by: { $0.minY < $1.minY }) ?? anchors[0]
        let edge = first.minX - margin(first, rightward: true, ignoringOutline: true)
        // With no detectable divider, exclude the list and its search field.
        let listEnd = contacts.filter { $0.minX >= edge && $0.maxX + side < first.minX && $0.midY > side }
            .flatMap { nearbyLabels(beside: $0, rightward: true) }.map(\.maxX).max()
        let left = listEnd ?? edge
        let right = first.maxX + margin(first, rightward: false, ignoringOutline: true)
        let center = (left + right) / 2
        if !senders.isEmpty && !contacts.contains(where: { $0.maxX <= edge }) {
            result += croppedContactNames(before: edge)
        }
        let fragments = lines.filter {
            $0.maxY < first.minY && $0.midY < side * 1.45 && $0.minX >= left && $0.maxX <= right
                && $0.height >= side * 0.28 && $0.height < side * 0.85 && !times.contains($0)
        }
        // Vision can split a title around an emoji. Join adjacent pieces on
        // one baseline before checking alignment, leaving subtitles separate.
        var headings: [CGRect] = []
        for part in fragments.sorted(by: { $0.minX < $1.minX }) {
            if let index = headings.lastIndex(where: { previous in
                let h = min(previous.height, part.height)
                return abs(previous.midY - part.midY) < h * 0.32
                    && (-0.25...0.85).contains((part.minX - previous.maxX) / h)
            }) {
                headings[index] = headings[index].union(part)
            } else {
                headings.append(part)
            }
        }
        for line in headings.sorted(by: { $0.minY < $1.minY }) {
            let portrait = squares.first {
                $0.minX >= left && $0.maxY < first.minY && ($0.minY...$0.maxY).contains(line.midY)
                    && (0.65...1.35).contains($0.height / side)
                    && (0...side * 0.7).contains(gap(from: $0, to: line, rightward: true))
            }
            let centered = abs(line.midX - center) < (right - left) * 0.12
            let aligned = abs(line.minX - first.minX) < side * 0.95
                || (isSquare(first) && (listEnd == nil ? line.minX - left < side * 1.5 : line.midX < center))
            guard centered || aligned || portrait != nil else { continue }
            // The top of a selection can cut off the previous sender while
            // leaving the centered text and lower part of their bubble.
            let insideBubble = components.contains { frame in
                guard frame.contains(line), frame.height > line.height * 1.25 else { return false }
                if frame.minY == 0 && frame.width < (right - left) * 0.95 { return true }
                if frame.width - line.width < side * 2 {
                    // A complete centered title button may also enclose the text.
                    let title = frame.minY > 0 && abs(frame.midX - center) < side * 0.2
                        && abs(frame.midX - line.midX) < side * 0.2
                    return !title
                }
                // A wrapped last line may be much shorter than its bubble.
                return lines.contains {
                    frame.contains($0) && abs($0.minX - line.minX) < line.height
                        && (0.8...2.5).contains(abs($0.midY - line.midY) / line.height)
                }
            }
            if insideBubble { continue }
            if let portrait, !avatars.contains(portrait) { result.append(portrait) }
            if !result.contains(where: { $0.contains(line) }) { result.append(line) }
            break // A subtitle or online status belongs to the next line.
        }
        // Keep the original anchors above: otherwise an adjacent or
        // clipped portrait with no OCR would lose its column evidence.
        if !receipts.isEmpty, !senders.isEmpty {
            avatars.removeAll { isReadReply($0, senders: senders) }
        }
        return result + avatars
    }
}
