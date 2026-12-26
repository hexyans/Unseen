import CoreText
import Foundation

enum SensitiveTextBounds {
    struct Fragment {
        let text: String
        let frame: CGRect
        let locate: (Range<String.Index>) -> CGRect?

        // Small text can be read upside down, or a portrait can turn into an
        // extra digit. Don't retry plain messages, clocks, or clean fields.
        func needsRetry(identities: [CGRect]) -> Bool {
            guard text.utf16.count >= 6 else { return false }
            let address = text.contains("@") || text.contains("®")
            let digits = text.lazy.filter(\.isNumber).prefix(3).count
            guard address || digits == 3 else { return false }
            if identities.contains(where: {
                frame.width > 1.5 * $0.width && frame.intersects($0)
                    && $0.height > 0 && (0.7...1.4).contains($0.width / $0.height)
            }) { return true }
            let mixed = text.contains { $0.isASCII && $0.isLetter }
            return (address || mixed) && SensitiveText.ranges(in: text).isEmpty
        }

        func replacement(in alternatives: [Fragment]) -> Fragment? {
            let minimum = max(1, SensitiveText.ranges(in: text).count)
            return alternatives.first {
                let overlap = frame.intersection($0.frame)
                return abs(frame.midY - $0.frame.midY) < frame.height * 0.45
                    && overlap.width >= frame.width * 0.45 && overlap.width >= $0.frame.width * 0.8
                    && SensitiveText.ranges(in: $0.text).count >= minimum
            }
        }

        func precedes(_ next: Fragment) -> Bool {
            let h = min(frame.height, next.frame.height)
            return h > 0 && abs(frame.midY - next.frame.midY) < h * 0.32
                && max(frame.height, next.frame.height) < h * 1.6
                && (-0.25 ... 0.85).contains((next.frame.minX - frame.maxX) / h)
        }
    }

    static func boxes(in fragments: [Fragment], image: CGImage) -> [CGRect] {
        // A spaced phone number can arrive as three separate observations.
        // Join only close neighbors on the same baseline, leaving layout OCR intact.
        var rows: [[Fragment]] = []
        for fragment in fragments.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            if let i = rows.lastIndex(where: { $0.last?.precedes(fragment) == true }) {
                rows[i].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        return rows.flatMap { row in
            if row.count == 1 {
                let part = row[0]
                return boxes(in: part.text, line: part.frame, image: image, locate: part.locate)
            }
            let text = row.map(\.text).joined(separator: " ")
            let line = row.reduce(CGRect.null) { $0.union($1.frame) }
            return boxes(in: text, line: line, image: image) { range in
                // Vision needs indices in each *original* string, including after emoji.
                let field = NSRange(range, in: text)
                var offset = 0, union = CGRect.null
                for part in row {
                    let span = NSRange(location: offset, length: part.text.utf16.count)
                    defer { offset = NSMaxRange(span) + 1 }
                    let hit = NSIntersectionRange(field, span)
                    guard hit.length > 0 else { continue }
                    let local = NSRange(location: hit.location - offset, length: hit.length)
                    guard let indices = Range(local, in: part.text), let box = part.locate(indices) else { return nil }
                    union = union.union(box)
                }
                return union.isNull ? nil : union
            }
        }
    }

    static func boxes(in text: String, line: CGRect, image: CGImage,
                      locate: (Range<String.Index>) -> CGRect?) -> [CGRect] {
        let fields = SensitiveText.ranges(in: text)
        guard !fields.isEmpty, !line.isEmpty else { return [] }
        let pad = max(2, line.height * 0.10)
        if fields.count == 1, fields[0] == text.startIndex..<text.endIndex {
            return [line.insetBy(dx: -pad, dy: -pad).integral]
        }

        let columns = Ink(image: image, line: line.insetBy(dx: -pad, dy: -pad))
        let type = CTFontCreateWithName("Helvetica" as CFString, line.height, nil)
        let layout = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): type
        ]))
        let width = max(1, CTLineGetTypographicBounds(layout, nil, nil, nil))
        func offset(_ index: String.Index) -> CGFloat {
            let advance = CTLineGetOffsetForStringIndex(layout, index.utf16Offset(in: text), nil)
            return line.minX + line.width * advance / width
        }

        return fields.compactMap { range in
            // Accurate recognition sometimes reports a word or the entire line.
            // Fall back to typeset advances for either implausible endpoint.
            let word = locate(range).flatMap { box -> CGRect? in
                guard !box.isEmpty, box.intersects(line),
                      box.minX > line.minX + 1 || box.maxX < line.maxX - 1 else { return nil }
                return box
            }
            func edge(_ index: String.Index, _ measured: CGFloat?, left: Bool) -> CGFloat {
                let estimate = offset(index)
                let x: CGFloat
                if let measured, abs(estimate - measured) < line.height * 1.25 {
                    x = measured
                } else {
                    x = estimate
                }
                let expanded = x + (left ? -1 : 1) * max(1, pad * 0.6)
                // Never jump to the far side of the first/last letter when
                // punctuation touches it and the only clear gap is inside the value.
                return columns?.gap(at: x, left: left, limit: line.height * 0.19) ?? expanded
            }
            let start = range.lowerBound == text.startIndex ? line.minX - pad : edge(range.lowerBound, word?.minX, left: true)
            let end = range.upperBound == text.endIndex ? line.maxX + pad : edge(range.upperBound, word?.maxX, left: false)
            guard end > start else { return nil }
            return CGRect(x: start, y: line.minY - pad, width: end - start, height: line.height + pad * 2).integral
        }
    }

    /// Find the nearest whitespace in the original pixels, even in unspaced CJK
    /// text. Sample only lines with embedded fields, independent of screen scale.
    private struct Ink {
        let origin: Int
        let columns: [Int]

        init?(image: CGImage, line: CGRect) {
            let rect = line.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard !rect.isEmpty, let strip = image.cropping(to: rect),
                  let ctx = CGContext(data: nil, width: strip.width, height: strip.height, bitsPerComponent: 8,
                    bytesPerRow: strip.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                  let data = ctx.data else { return nil }
            ctx.draw(strip, in: CGRect(origin: .zero, size: rect.size))
            let pixels = data.assumingMemoryBound(to: UInt8.self)
            origin = Int(rect.minX)
            columns = (0..<strip.width).map { x in
                var contrast = 0
                for y in 1..<strip.height {
                    let p = pixels + y * ctx.bytesPerRow + x * 4
                    for channel in 0..<4 {
                        contrast = max(contrast, abs(Int(p[channel]) - Int(p[channel - ctx.bytesPerRow])))
                    }
                }
                return contrast
            }
        }

        func gap(at x: CGFloat, left: Bool, limit: CGFloat) -> CGFloat? {
            let anchor = Int(x.rounded()) - origin
            let direction = left ? -1 : 1
            let radius = max(1, Int(limit.rounded()))
            var faint: Int?
            var best = 150
            for distance in 0...radius {
                for step in [direction, -direction] {
                    let column = anchor + (step < 0 ? -1 : 0) + distance * step
                    guard columns.indices.contains(column) else { continue }
                    let edge = origin + column + (left ? 0 : 1)
                    if columns[column] <= 14 {
                        // Vision may count most of a space as part of a word.
                        // Trim only verified background. Keep a small margin.
                        for n in 1...(2 * radius) {
                            let inside = column - direction * n
                            guard columns.indices.contains(inside) else { break }
                            if columns[inside] > 14 {
                                let trim = max(0, n - max(1, radius / 2))
                                return CGFloat(edge - direction * trim)
                            }
                        }
                        return CGFloat(edge)
                    }
                    // At small sizes even the gap can contain antialiasing.
                    // Include its faintest column so a thin stroke stays covered.
                    let outside = column + direction
                    let neighbor = columns.indices.contains(outside) ? columns[outside] : 0
                    let score = columns[column] + neighbor / 8 + distance * 5
                    if score < best { best = score; faint = edge }
                }
            }
            return faint.map { CGFloat($0) }
        }
    }
}
