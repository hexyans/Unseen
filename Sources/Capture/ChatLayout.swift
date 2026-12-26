import Foundation

/// Top-left pixels, measured relative to the avatar rather than a fixed screen scale.
struct ChatLayout {
    let width: CGFloat
    let components: [CGRect]
    let lines: [CGRect]
    var dividers: [CGFloat] = []
    var times: [CGRect] = []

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
        abs(box.width - box.height) < box.width * 0.18
    }

    private func clipped(_ box: CGRect, rightward: Bool) -> Bool {
        box.width < box.height && box.width >= box.height * 0.12
            && margin(box, rightward: rightward) <= box.height * 0.08
    }

    private func sameColumn(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.midX - b.midX) < b.width * 0.12 && abs(a.width - b.width) < b.width * 0.15
            && abs(a.height - b.height) < b.height * 0.15
    }

    private func hasNameAndPreview(_ lines: [CGRect], beside box: CGRect) -> Bool {
        let side = box.height
        return lines.contains { name in
            name.midY < box.minY + side * 0.35 && lines.contains { preview in
                preview.minY > name.maxY && abs(preview.minX - name.minX) < side * 0.25
                    && (0.6...1.05).contains((preview.midY - box.minY) / side)
            }
        }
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
        return (items ?? lines).filter {
            // The next message's text cannot identify an earlier sticker.
            $0.minY < box.maxY && $0.midY >= box.minY - side * 0.16
                && $0.height < side * 0.74 && $0.height > side * 0.16
                && (0...side * 1.25).contains(gap(from: box, to: $0, rightward: rightward))
                && !times.contains($0)
        }
    }

    private func hasTwoGlyphRows(beside box: CGRect) -> Bool {
        let glyphs = nearbyLabels(beside: box, rightward: true, from: components)
        let upper = glyphs.filter { $0.midY < box.minY + box.height * 0.35 }.reduce(CGRect.null) { $0.union($1) }
        let lower = glyphs.filter { $0.midY > box.minY + box.height * 0.6 }.reduce(CGRect.null) { $0.union($1) }
        return upper.width > box.height * 0.3 && lower.width > box.height * 0.45
            && hasNameAndPreview([upper, lower], beside: box)
    }

    // A short reply can be as square as the avatar. Look for the outer tile
    // first, before an adjacent timestamp or another reply can confirm a column.
    private func isShortMessage(_ box: CGRect, beside avatar: CGRect) -> Bool {
        let side = avatar.height
        let rightward = box.midX > avatar.midX
        let offset = (box.minY - avatar.minY) / side
        guard (0...side * 0.8).contains(gap(from: avatar, to: box, rightward: rightward)),
              (0.78...1.25).contains(box.height / side),
              (-0.2...0.95).contains(offset),
              nearPaneEdge(avatar, rightward: rightward) else { return false }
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
        let center = box.insetBy(dx: box.width * 0.22, dy: box.height * 0.22)
        return (0.03...0.22).contains(offset) && components.contains { center.contains($0) }
    }

    // Small, faint and emoji-only labels may have no OCR result. Follow adjacent
    // glyphs in the name row, stopping before a timestamp or a separate pane.
    private func extendName(_ label: CGRect, beside box: CGRect, rightward: Bool, bottom: CGFloat) -> CGRect {
        let side = max(box.width, box.height)
        func distance(_ item: CGRect) -> CGFloat { gap(from: box, to: item, rightward: rightward) }
        let glyphs = components.filter { item in
            // Downsampling a pale message may leave a thin rim, not text.
            item.minY >= box.minY - side * 0.15 && item.maxY <= bottom
                && item.height >= side * 0.09 && (item.height >= side * 0.18 || item.width <= item.height * 6)
                && (0..<side * 7).contains(distance(item)) && !times.contains { $0.intersects(item) }
        }.sorted { distance($0) < distance($1) }
        var name = label
        for glyph in glyphs {
            let reach = name.isNull ? side * 0.65 : distance(name) + name.width + side * 0.48
            if distance(glyph) > reach { break }
            name = name.union(glyph)
        }
        return name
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

    func regions() -> [CGRect] {
        let minimum = max(15, width / 75)
        let candidates = components.filter {
            let side = max($0.width, $0.height)
            return side >= minimum && side <= width * 0.24
                && (isSquare($0) || clipped($0, rightward: true) || clipped($0, rightward: false))
        }
        // Bound the work for photographic/noisy selections.
        guard candidates.count < 450 else { return [] }
        let groups = groupPortraits(minimum: minimum)
        var squares = (candidates + groups).filter { box in
            let center = CGPoint(x: box.midX, y: box.midY)
            // A printed Chinese character or an emoji in a bubble also has a square contour.
            return !lines.contains { $0.contains(center) && $0.height >= box.height * 0.72 }
                && !groups.contains { $0.height > box.height && $0.contains(center) }
                && !components.contains {
                    $0.width > box.width && $0.height > box.height && $0.contains(box)
                        && !isRowHighlight($0, around: box)
                }
        }
        let profile = squares.first { isProfile($0, among: squares) }
        var result = [CGRect]()
        if let profile {
            result.append(profile)
            squares.removeAll { $0.midX <= profile.maxX }
        }
        let shortMessages = squares.filter { box in
            isSquare(box) && squares.contains { isShortMessage(box, beside: $0) }
        }
        squares.removeAll { shortMessages.contains($0) }
        var avatars = [CGRect]()
        var contacts = [CGRect]()
        var unmatched = [CGRect]()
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
                $0.height >= side * 0.68
                    && $0.minY >= box.minY - side * 0.22 && $0.minY <= box.minY + side * 0.95
                    && ($0.width >= side * 0.85 || shortMessages.contains($0))
            }
            var matched = false
            for rightward in [true, false] {
                // A contact next to the rail has its label on the right. OCR may
                // otherwise supply a navigation icon as a nickname on the left.
                if !rightward, let profile, box.minX - profile.maxX < side { continue }
                func distance(_ r: CGRect) -> CGFloat { gap(from: box, to: r, rightward: rightward) }
                let bubble = row.filter {
                    // A transparent sticker can leave space before the first visible pixels.
                    (0...side * 0.8).contains(distance($0))
                        && ($0.width > side * 1.22 || $0.height > side * 1.25 || shortMessages.contains($0))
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
                // A bubble starting level with the avatar is a direct message, not a name.
                if let bubble, bubble.minY < box.minY + side * 0.32 { continue }
                let bottom = min(bubble?.minY ?? box.maxY, box.minY + side * 0.59)
                var name = nearby.filter {
                    $0.midY < box.minY + side * 0.35 && $0.maxY <= bottom + side * 0.06
                }.reduce(CGRect.null) { $0.union($1) }
                if bubble != nil || repeated || contactRow {
                    name = extendName(name, beside: box, rightward: rightward, bottom: bottom)
                }
                if !name.isNull {
                    result.append(name)
                    if rightward && repeated && bubble == nil { contacts.append(box) }
                }
            }
            if matched { avatars.append(box) } else { unmatched.append(original) }
        }
        // Propagate a confirmed column to image/voice rows lacking readable text.
        for box in unmatched {
            if avatars.contains(where: { sameColumn($0, box) }) {
                result.append(box)
                if contacts.contains(where: { sameColumn($0, box) }) {
                    let name = extendName(.null, beside: box, rightward: true, bottom: box.minY + box.height * 0.59)
                    if !name.isNull { result.append(name) }
                }
            }
        }
        guard !avatars.isEmpty else { return result }
        let side = avatars.map(\.width).sorted()[avatars.count / 2]
        let first = avatars.filter { $0.width > side * 0.7 }.min(by: { $0.minY < $1.minY }) ?? avatars[0]
        for line in lines where line.maxY < first.minY && line.midY < side * 1.45
            && line.height >= side * 0.28 && line.height < side * 0.85 && !times.contains(line) {
            let centered = abs(line.midX - width / 2) < width * 0.12
            let aligned = abs(line.minX - first.minX) < side * 0.95
                || (isSquare(first) && line.minX < side * 1.5)
            // A cropped contact name above the first chat message has already
            // been covered. A second mask would make it hard to toggle off.
            guard centered || aligned, !result.contains(where: { $0.contains(line) }) else { continue }
            // The top of a selection can cut off the previous sender while
            // leaving the centered text and lower part of their bubble.
            let insideBubble = components.contains { frame in
                guard frame.contains(line), frame.height > line.height * 1.25 else { return false }
                if frame.width - line.width < side * 2 {
                    // A complete centered title button may also enclose the text.
                    let title = frame.minY > 0 && abs(frame.midX - width / 2) < side * 0.2
                        && abs(frame.midX - line.midX) < side * 0.2
                    return !title
                }
                // A wrapped last line may be much shorter than its bubble.
                return lines.contains {
                    frame.contains($0) && abs($0.minX - line.minX) < line.height
                        && (0.8...2.5).contains(abs($0.midY - line.midY) / line.height)
                }
            }
            if !insideBubble { result.append(line) }
        }
        return result + avatars
    }
}
