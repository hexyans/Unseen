import Foundation

/// Top-left pixels, measured relative to the avatar rather than a fixed screen scale.
struct ChatLayout {
    let width: CGFloat
    let components: [CGRect]
    let lines: [CGRect]
    var dividers: [CGFloat] = []

    /// Distance to the edge on the avatar side of the message, including internal panes.
    private func margin(_ box: CGRect, rightward: Bool) -> CGFloat {
        if rightward {
            return box.minX - (dividers.last { $0 <= box.minX } ?? 0)
        }
        return (dividers.first { $0 >= box.maxX } ?? width) - box.maxX
    }

    private func isSquare(_ box: CGRect) -> Bool {
        abs(box.width - box.height) < box.width * 0.18
    }

    private func clipped(_ box: CGRect, rightward: Bool) -> Bool {
        box.width < box.height && box.width >= box.height * 0.35
            && margin(box, rightward: rightward) <= box.height * 0.08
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
        var squares = candidates.filter { box in
            let center = CGPoint(x: box.midX, y: box.midY)
            // A printed Chinese character or an emoji in a bubble also has a square contour.
            return !lines.contains { $0.contains(center) && $0.height >= box.height * 0.72 }
                && !components.contains { $0.width > box.width && $0.height > box.height && $0.contains(box) }
        }
        let profile = squares.first { isProfile($0, among: squares) }
        var result = [CGRect]()
        if let profile {
            result.append(profile)
            squares.removeAll { $0.midX <= profile.maxX }
        }
        var avatars = [CGRect]()
        for original in squares {
            // Pale edges can disappear against the chat background. Restore the full bounds
            // from a larger peer on the same vertical axis instead of masking only its artwork.
            let peer = squares.filter {
                isSquare($0) == isSquare(original) && abs($0.midX - original.midX) < $0.width * 0.12
                    && $0.width <= original.width * 1.55
            }.max { $0.width < $1.width } ?? original
            let box = CGRect(x: peer.minX, y: original.midY - peer.height / 2,
                             width: peer.width, height: peer.height)
            let side = max(box.width, box.height)
            let repeated = squares.contains {
                abs($0.midX - box.midX) < side * 0.12 && abs($0.width - side) < side * 0.15
                    && abs($0.midY - box.midY) > side
            }
            // Search both directions. A left-hand avatar can be right of the screenshot
            // midpoint when capturing the entire app, including a wide conversation list.
            let row = components.filter {
                $0.width >= side * 0.85 && $0.height >= side * 0.68
                    && $0.minY >= box.minY - side * 0.22 && $0.minY <= box.minY + side * 0.95
            }
            var matched = false
            for rightward in [true, false] {
                // A contact next to the rail has its label on the right. OCR may
                // otherwise supply a navigation icon as a nickname on the left.
                if !rightward, let profile, box.minX - profile.maxX < side { continue }
                func gap(_ r: CGRect) -> CGFloat {
                    rightward ? r.minX - box.maxX : box.minX - r.maxX
                }
                let bubble = row.filter {
                    // A transparent sticker can leave space before the first visible pixels.
                    (0...side * 0.8).contains(gap($0)) && ($0.width > side * 1.22 || $0.height > side * 1.25)
                }.min { gap($0) < gap($1) }
                // A truncated rectangle needs a message on its intact side. Text alone
                // would also match sidebar controls and pieces of clipped glyphs.
                if !isSquare(box) && (bubble == nil || !clipped(box, rightward: rightward)) { continue }
                let nearby = lines.filter {
                    (0...side * 1.25).contains(gap($0)) && (-0.16...1.6).contains(($0.midY - box.minY) / side)
                        && $0.height < side * 0.74 && $0.height > side * 0.16
                }
                // A pane edge alone is weak evidence for a labeled icon. Require
                // an adjacent bubble or media item to use an internal divider.
                let paneEdge = margin(box, rightward: rightward) <= side * 1.65
                let outerEdge = (rightward ? box.minX : width - box.maxX) <= side * 1.65
                guard (bubble != nil && (paneEdge || repeated || !nearby.isEmpty))
                    || (!nearby.isEmpty && (outerEdge || repeated)) else { continue }
                matched = true
                // A bubble starting level with the avatar is a direct message, not a name.
                if let bubble, bubble.minY < box.minY + side * 0.32 { continue }
                let bottom = min(bubble?.minY ?? box.maxY, box.minY + side * 0.59)
                var name = nearby.filter {
                    $0.midY < box.minY + side * 0.35 && $0.maxY <= bottom + side * 0.06
                }.reduce(CGRect.null) { $0.union($1) }
                if bubble != nil || repeated {
                    // Small, faint and emoji-only labels frequently produce no OCR observation.
                    let glyphs = components.filter {
                        $0.minY >= box.minY - side * 0.15 && $0.maxY <= bottom
                            && $0.height >= side * 0.09 && gap($0) >= 0 && gap($0) < side * 7
                    }.sorted { gap($0) < gap($1) }
                    for glyph in glyphs {
                        let reach = name.isNull ? side * 0.65 : gap(name) + name.width + side * 0.48
                        if gap(glyph) > reach { break }
                        name = name.union(glyph)
                    }
                }
                if !name.isNull { result.append(name) }
            }
            if matched { avatars.append(box) }
        }
        // Propagate a confirmed column to image/voice rows lacking readable text.
        for box in squares where !avatars.contains(box) {
            if avatars.contains(where: { abs($0.midX - box.midX) < box.width * 0.12
                && abs($0.width - box.width) < box.width * 0.15
                && abs($0.height - box.height) < box.height * 0.15 }) {
                result.append(box)
            }
        }
        guard !avatars.isEmpty else { return result }
        let side = avatars.map(\.width).sorted()[avatars.count / 2]
        let first = avatars.filter { $0.width > side * 0.7 }.min(by: { $0.minY < $1.minY }) ?? avatars[0]
        for line in lines where line.maxY < first.minY && line.midY < side * 1.45
            && line.height >= side * 0.28 && line.height < side * 0.85 {
            let centered = abs(line.midX - width / 2) < width * 0.12
            let aligned = abs(line.minX - first.minX) < side * 0.95
                || (isSquare(first) && line.minX < side * 1.5)
            if centered || aligned { result.append(line) }
        }
        return result + avatars
    }
}
