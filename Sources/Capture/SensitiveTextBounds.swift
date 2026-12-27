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
            // A clean email can share a row with a misread phone (and vice versa).
            // Check the gaps independently so matched fields don't supply digits or @.
            func suspicious(_ part: Substring) -> Bool {
                if part.contains("@") || part.contains("®") { return true }
                return part.contains { $0.isASCII && $0.isLetter }
                    && part.lazy.filter(\.isNumber).prefix(3).count == 3
            }
            var start = text.startIndex
            for field in SensitiveText.ranges(in: text) {
                if suspicious(text[start..<field.lowerBound]) { return true }
                start = field.upperBound
            }
            return suspicious(text[start...])
        }

        func covers(_ alternative: Fragment) -> Bool {
            let other = alternative.frame
            return abs(frame.midY - other.midY) < frame.height * 0.45
                && frame.intersection(other).width >= other.width * 0.8
        }

        func precedes(_ next: Fragment) -> Bool {
            let h = min(frame.height, next.frame.height)
            return h > 0 && abs(frame.midY - next.frame.midY) < h * 0.32
                && max(frame.height, next.frame.height) < h * 1.6
                && (-0.25 ... 0.85).contains((next.frame.minX - frame.maxX) / h)
        }
    }

    private struct Field {
        let value: Substring
        let line: CGRect
        let box: CGRect

        func shouldReplace(with other: Field) -> Bool {
            func comparable(_ s: Substring) -> String {
                s.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).filter { !$0.isWhitespace }
            }
            let first = comparable(value), second = comparable(other.value)
            if first != second {
                // An email can contain a valid phone number or handle. Keep
                // the complete field regardless of which pass found it.
                if first.contains(second) { return false }
                if second.contains(first) { return true }
            } else if other.line.width < line.width {
                return true
            }
            // A portrait joined to text can make an observation abnormally tall.
            return other.box.height < box.height * 0.8
        }
    }

    // A second reading may split a row into several observations, or recover
    // just one of two numbers. Reconcile individual fields, never whole lines.
    static func boxes(in fragments: [Fragment], image: CGImage, retrying rows: [Fragment] = [],
                      with alternatives: [Fragment] = []) -> [CGRect] {
        var result = fields(in: fragments, image: image)
        let candidates = alternatives.filter { part in rows.contains { $0.covers(part) } }
        for field in fields(in: candidates, image: image) {
            let patch = field.box
            let matches = result.indices.filter { i in
                let box = result[i].box
                return abs(box.midY - patch.midY) < max(box.height, patch.height) * 0.45
                    && box.intersection(patch).width > min(box.width, patch.width) * 0.6
            }
            if matches.isEmpty {
                result.append(field)
            } else if matches.count == 1, let i = matches.first, result[i].shouldReplace(with: field) {
                result[i] = field
            }
        }
        return result.map(\.box)
    }

    private static func fields(in fragments: [Fragment], image: CGImage) -> [Field] {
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
                return fields(in: part.text, line: part.frame, image: image, locate: part.locate)
            }
            let text = row.map(\.text).joined(separator: " ")
            let line = row.reduce(CGRect.null) { $0.union($1.frame) }
            return fields(in: text, line: line, image: image) { range in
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
        fields(in: text, line: line, image: image, locate: locate).map(\.box)
    }

    private static func fields(in text: String, line: CGRect, image: CGImage,
                               locate: (Range<String.Index>) -> CGRect?) -> [Field] {
        let fields = SensitiveText.ranges(in: text)
        guard !fields.isEmpty, !line.isEmpty else { return [] }
        let pad = max(2, line.height * 0.10)
        if fields.count == 1, fields[0] == text.startIndex..<text.endIndex {
            return [Field(value: text[...], line: line, box: line.insetBy(dx: -pad, dy: -pad).integral)]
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
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            let opening = before == "[" || before == "［"
            let closing = after == "]" || after == "］"
            func uniformOffset(_ index: String.Index) -> CGFloat {
                line.minX + line.width * CGFloat(index.utf16Offset(in: text)) / CGFloat(text.utf16.count)
            }

            // An OCR-only pair of brackets must not turn the strokes of a
            // zero into mask edges. At a line boundary we know where to
            // look for the outer mark. Within a line, check both marks.
            func missingBrackets() -> Bool {
                guard opening, closing, let columns else { return false }
                let first = text.index(before: range.lowerBound), last = text.index(after: range.upperBound)
                let atStart = first == text.startIndex, atEnd = last == text.endIndex
                // A uniform advance is unreliable in a mix of narrow and wide scripts.
                let useUniform = !atStart && !atEnd && text.utf8.allSatisfy { $0 < 128 }
                func missing(_ position: (String.Index) -> CGFloat) -> Bool {
                    if !atEnd || atStart {
                        let seen = columns.hasBracket(from: position(first), to: position(range.lowerBound),
                                                      left: true, height: line.height, inset: useUniform)
                        if seen || atStart { return !seen }
                    }
                    return !columns.hasBracket(from: position(range.upperBound), to: position(last),
                                               left: false, height: line.height, inset: useUniform)
                }
                return missing(offset) || (useUniform && missing(uniformOffset))
            }
            let missing = missingBrackets()

            func edge(_ index: String.Index, _ measured: CGFloat?, left: Bool) -> CGFloat {
                let estimate = offset(index)
                // A word box can include one adjacent character at either
                // end. Be stricter when it expands into the surrounding text.
                let wordEdge = measured.flatMap { value -> CGFloat? in
                    let expands = left ? value < estimate : value > estimate
                    return abs(estimate - value) < line.height * (expands ? 0.95 : 1.25) ? value : nil
                }
                let x = wordEdge ?? estimate
                let expanded = x + (left ? -1 : 1) * max(1, pad * 0.6)
                // Only consider a misread I or L if recognition excluded
                // it from the value and found the opposite bracket.
                let bracket = left ? opening || (closing && (before == "I" || before == "L"))
                                   : closing || (opening && after == "I")
                guard bracket else {
                    return columns?.gap(at: x, left: left, limit: line.height * 0.19) ?? expanded
                }

                // OCR may include a whole fullwidth bracket. Keep its inner
                // stroke in range without following the box into nearby text.
                let uniform = uniformOffset(index)
                let wide = left ? before == "［" : after == "］"
                let anchor = wide ? nil : wordEdge
                let center = anchor ?? (estimate + uniform) / 2
                let radius = anchor == nil ? abs(estimate - uniform) / 2 : 0
                if !missing, let tip = columns?.bracketEdge(at: center, left: left, height: line.height, radius: radius) {
                    return tip + (left ? -1 : 1) // include a shared antialiased pixel
                }
                // Keep the word or the wider estimate if no bracket is visible.
                let outer = left ? min(estimate, uniform) : max(estimate, uniform)
                let reliable = wordEdge ?? measured.flatMap { abs($0 - uniform) < line.height * 0.75 ? $0 : nil }
                guard let reliable else { return outer + (left ? -pad : pad) }
                // Do not widen an already generous word box through empty space.
                if let columns, columns.isClear(around: reliable, margin: pad) { return reliable }
                return reliable + (left ? -pad : pad)
            }
            let start = range.lowerBound == text.startIndex ? line.minX - pad : edge(range.lowerBound, word?.minX, left: true)
            let end = range.upperBound == text.endIndex ? line.maxX + pad : edge(range.upperBound, word?.maxX, left: false)
            guard end > start else { return nil }
            let box = CGRect(x: start, y: line.minY - pad, width: end - start, height: line.height + pad * 2)
            return Field(value: text[range], line: line, box: box.integral)
        }
    }

    /// Find the nearest whitespace in the original pixels, even in unspaced CJK
    /// text. Sample only lines with embedded fields, independent of screen scale.
    private struct Ink {
        let stripContext: CGContext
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
            stripContext = ctx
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

        // Use contrast relative to this column. A pale bracket beside
        // dark text can be much fainter than a stroke inside the value.
        private func band(_ column: Int, rows: Range<Int>, thickness: Int? = nil) -> ClosedRange<Int>? {
            guard columns.indices.contains(column), columns[column] > 3, let data = stripContext.data else { return nil }
            let stride = stripContext.bytesPerRow
            let pixels = data.assumingMemoryBound(to: UInt8.self) + 4 * column
            var rise = 0, fall = 0, first = 0, last = 0
            for y in rows {
                let p = pixels + y * stride
                for channel in 0..<4 {
                    let delta = Int(p[channel]) - Int(p[channel - stride])
                    rise = max(rise, delta)
                    fall = max(fall, -delta)
                    if abs(delta) * 3 > columns[column] {
                        if first == 0 { first = y }
                        last = y
                    }
                }
            }
            guard first > 0 else { return nil }
            if let thickness, last - first > thickness || min(rise, fall) * 4 < columns[column] { return nil }
            return first...last
        }

        func hasBracket(from start: CGFloat, to end: CGFloat, left: Bool, height: CGFloat, inset: Bool) -> Bool {
            // Ignore letter edges drifting into a projected bracket. Allow
            // a tall stem just beyond the estimate in a monospaced font.
            let trim = inset ? min(height * 0.1, (end - start) / 3) : 0
            let i = max(0, Int(ceil(start + (left ? 0 : trim))) - origin)
            let j = min(columns.endIndex, Int(floor(end - (left ? trim : 0))) - origin)
            guard i < j, !columns[i..<j].contains(where: { $0 > 3 }) else { return true }
            let extra = inset ? Int(trim + 1) : max(1, Int(height * 0.15))
            for dx in 0...extra {
                let column = left ? j + dx : i - dx - 1
                if let marks = band(column, rows: 1..<stripContext.height),
                   CGFloat(marks.upperBound - marks.lowerBound) >= height * 0.8 { return true }
            }
            return false
        }

        // A vertical slice through a bracket tip crosses two short horizontal
        // strokes. A wide band can belong to a neighboring ideograph.
        func bracketEdge(at x: CGFloat, left: Bool, height: CGFloat, radius: CGFloat) -> CGFloat? {
            let mid = max(1, stripContext.height / 2)
            let anchor = Int(x.rounded()) - origin
            let thickness = max(3, Int(height / 3))
            let outside = Int(height * 1.25)
            let inside = min(outside, Int(max(radius, height * 0.65)))
            var best = Int(height * 0.6)
            var result: Int?
            for distance in -inside...outside {
                let column = anchor + (left ? -distance - 1 : distance)
                guard let top = band(column, rows: 1..<mid, thickness: thickness),
                      let bottom = band(column, rows: mid..<stripContext.height, thickness: thickness) else { continue }
                let span = bottom.upperBound - top.lowerBound
                guard span >= best else { continue }
                // Prefer the inner tip of one bracket, but the outer mark over
                // a separate capital or serif of the same height.
                if let result, span == best, abs(result - column) <= Int(height * 0.25) { continue }
                best = span
                result = column
            }
            return result.map { CGFloat(origin + $0 + (left ? 1 : 0)) }
        }

        func isClear(around x: CGFloat, margin: CGFloat) -> Bool {
            let i = max(0, Int(floor(x - margin)) - origin)
            let j = min(columns.endIndex, Int(ceil(x + margin)) - origin)
            return i < j && columns[i..<j].allSatisfy { $0 <= 3 }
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
                                let margin = max(1, radius / 2)
                                if n >= margin { return CGFloat(edge - direction * (n - margin)) }

                                // A tight word box can leave just one blank column
                                // beside a narrow glyph. Recover up to two pixels
                                // of margin without crossing even a faint stroke.
                                var extra = 0
                                while extra < min(2, margin - n) {
                                    let outside = column + direction * (extra + 1)
                                    guard columns.indices.contains(outside), columns[outside] == 0 else { break }
                                    extra += 1
                                }
                                return CGFloat(edge + direction * extra)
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
