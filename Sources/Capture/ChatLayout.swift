import Foundation

/// Top-left pixels, measured relative to the avatar rather than a fixed screen scale.
struct ChatLayout {
    let width: CGFloat
    let components: [CGRect]
    let lines: [CGRect]

    func regions() -> [CGRect] {
        let minimum = max(15, width / 75)
        let candidates = components.filter {
            $0.width >= minimum && $0.width <= width * 0.24 && abs($0.width - $0.height) < $0.width * 0.18
        }
        // Bound the work for photographic/noisy selections.
        guard candidates.count < 450 else { return [] }
        let squares = candidates.filter { box in
            let center = CGPoint(x: box.midX, y: box.midY)
            // A printed Chinese character or an emoji in a bubble also has a square contour.
            return !lines.contains { $0.contains(center) && $0.height >= box.height * 0.72 }
                && !components.contains { $0.width > box.width && $0.height > box.height && $0.contains(box) }
        }
        var result = [CGRect]()
        var avatars = [CGRect]()
        for original in squares {
            // Pale edges can disappear against the chat background. Restore the full bounds
            // from a larger peer on the same vertical axis instead of masking only its artwork.
            let peer = squares.filter {
                abs($0.midX - original.midX) < $0.width * 0.12 && $0.width <= original.width * 1.55
            }.max { $0.width < $1.width } ?? original
            let box = CGRect(x: peer.minX, y: original.midY - peer.height / 2,
                             width: peer.width, height: peer.height)
            let side = box.width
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
                func gap(_ r: CGRect) -> CGFloat {
                    rightward ? r.minX - box.maxX : box.minX - r.maxX
                }
                let bubble = row.filter {
                    (0...side * 0.72).contains(gap($0)) && ($0.width > side * 1.22 || $0.height > side * 1.25)
                }.min { gap($0) < gap($1) }
                let nearby = lines.filter {
                    (0...side * 1.25).contains(gap($0)) && (-0.16...1.6).contains(($0.midY - box.minY) / side)
                        && $0.height < side * 0.74 && $0.height > side * 0.16
                }
                let atEdge = (rightward ? box.minX : width - box.maxX) <= side * 1.65
                guard (bubble != nil && (atEdge || repeated || !nearby.isEmpty))
                    || (!nearby.isEmpty && (atEdge || repeated)) else { continue }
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
                && abs($0.width - box.width) < box.width * 0.15 }) {
                result.append(box)
            }
        }
        guard !avatars.isEmpty else { return [] }
        let side = avatars.map(\.width).sorted()[avatars.count / 2]
        let first = avatars.filter { $0.width > side * 0.7 }.min(by: { $0.minY < $1.minY }) ?? avatars[0]
        for line in lines where line.maxY < first.minY && line.midY < side * 1.45
            && line.height >= side * 0.28 && line.height < side * 0.85 {
            let centered = abs(line.midX - width / 2) < width * 0.12
            let aligned = abs(line.minX - first.minX) < side * 0.95 || line.minX < side * 1.5
            if centered || aligned { result.append(line) }
        }
        return result + avatars
    }
}
