import Vision

enum PrivacyScan {
    static func chatTimeSuffix(_ text: String) -> Range<String.Index>? {
        let clock = #/
            (?i)(?:^|\s+|\p{Han}|…|\.{2,})
            (
                (?:[•·:：]\s*)?
                (?:(?:上午|下午)\s*)?
                (?:[01]?\d|2[0-3])[:：][0-5]\d(?:[:：][0-5]\d)?\s*(?:am|pm)?
            )\s*$
            /#
        let day = #/
            (?i)(?:^|\s+|\p{Han}|…|\.{2,})
            (yesterday|today|昨天|今天|(?:星期|周)[一二三四五六日天]|
             mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)
            \s*$
            /#
        let time = text.firstMatch(of: clock)?.1
        let prefix = text[..<(time?.startIndex ?? text.endIndex)]
        if let date = prefix.firstMatch(of: day)?.1 {
            return date.startIndex..<(time?.endIndex ?? date.endIndex)
        }
        return time.map { $0.startIndex..<$0.endIndex }
    }

    static func sensitive(_ line: String) -> Bool {
        !SensitiveText.ranges(in: line).isEmpty
    }

    /// Vision uses bottom-left unit rectangles. Layout heuristics work in top-left pixels.
    static func detect(_ image: CGImage) throws -> [CGRect] {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        func pixels(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * width, y: (1 - r.maxY) * height, width: r.width * width, height: r.height * height)
        }
        func textRequest() -> VNRecognizeTextRequest {
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = TextRecognition.recognitionLanguages
            request.usesLanguageCorrection = false
            request.recognitionLevel = .accurate
            return request
        }
        func fragment(_ candidate: VNRecognizedText, _ frame: CGRect) -> SensitiveTextBounds.Fragment {
            .init(text: candidate.string, frame: frame) { range in
                guard let word = try? candidate.boundingBox(for: range) else { return nil }
                return pixels(word.boundingBox)
            }
        }
        let text = textRequest()
        let faces = VNDetectFaceRectanglesRequest()
        let codes = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        let dark = hasDarkBackground(image)
        if dark, let light = textCopy(image, invert: true, gray: false) {
            try handler.perform([faces, codes])
            try Task.checkCancellation()
            try VNImageRequestHandler(cgImage: light).perform([text])
        } else {
            try handler.perform([text, faces, codes])
        }
        try Task.checkCancellation()
        var facesAndCodes = (codes.results ?? []).map { pixels($0.boundingBox) }
        for face in faces.results ?? [] {
            let r = pixels(face.boundingBox)
            facesAndCodes.append(r.insetBy(dx: -0.18 * r.width, dy: -0.25 * r.height))
        }
        var fragments: [SensitiveTextBounds.Fragment] = []
        var times: [CGRect] = []
        for observation in text.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let r = pixels(observation.boundingBox)
            let value = candidate.string
            if let range = chatTimeSuffix(value) {
                if value[..<range.lowerBound].allSatisfy(\.isWhitespace) {
                    times.append(r)
                } else if let word = try? candidate.boundingBox(for: range) {
                    let time = pixels(word.boundingBox)
                    if time.minX > r.minX + r.height * 0.5 { times.append(time) }
                }
            }
            fragments.append(fragment(candidate, r))
        }
        return try regions(in: image, fragments: fragments, times: times, facesAndCodes: facesAndCodes) {
            guard let gray = textCopy(image, invert: dark, gray: true) else { return [] }
            let retry = textRequest()
            try? VNImageRequestHandler(cgImage: gray).perform([retry])
            return (retry.results ?? []).compactMap { observation in
                observation.topCandidates(1).first.map { fragment($0, pixels(observation.boundingBox)) }
            }
        }
    }

    /// Combine observations in top-left pixels before normalizing for the annotation canvas.
    static func regions(in image: CGImage, fragments: [SensitiveTextBounds.Fragment], times: [CGRect],
                        facesAndCodes: [CGRect], reread: () -> [SensitiveTextBounds.Fragment]) throws -> [CGRect] {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let receipts = fragments.filter { $0.text == "Read" || $0.text == "已读" }.map(\.frame)
        let uncertain = receipts.isEmpty ? [] : fragments.filter { $0.text.allSatisfy(\.isWhitespace) }.map(\.frame)
        let identities = chatRegions(image, lines: fragments.map(\.frame), times: times,
                                     receipts: receipts, protected: facesAndCodes + uncertain)
        try Task.checkCancellation()
        // A grayscale pass can recover garbled digits. Its layout can be less
        // accurate, so keep the original names, timestamps and clean observations.
        let retries = fragments.filter {
            !times.contains($0.frame) && $0.needsRetry(identities: identities)
        }
        let alternatives = retries.isEmpty ? [] : reread()
        try Task.checkCancellation()
        let fields = SensitiveTextBounds.boxes(in: fragments, image: image, retrying: retries, with: alternatives)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        // Text fields already stop at the gap between glyphs. Extra padding here
        // would pixelate the next word when there's no space before or after a field.
        let padded = (facesAndCodes + identities).map { r in
            let pad = max(2, min(r.width, r.height) * 0.10)
            // OCR coordinates can end inside an edge pixel. Leave one extra
            // horizontal pixel for the outer strokes of wide name labels.
            let horizontal = r.width > 2 * r.height ? pad + 1 : pad
            return r.insetBy(dx: -horizontal, dy: -pad).integral
        }
        let normalized: [CGRect] = (padded + fields).compactMap { r in
            let box = r.intersection(bounds)
            guard !box.isEmpty else { return nil }
            return CGRect(x: box.minX / width, y: box.minY / height,
                          width: box.width / width, height: box.height / height)
        }
        // A face or OCR line entirely inside an avatar should toggle with that avatar.
        var unique: [CGRect] = []
        for box in normalized.sorted(by: { $0.width * $0.height > $1.width * $1.height }) {
            if !unique.contains(where: { $0.contains(box) }) { unique.append(box) }
        }
        return unique
    }

    /// Vision can read small light-on-dark numbers upside down. Correct the
    /// contrast for OCR only, keeping colors and geometry intact for all other scans.
    private static func hasDarkBackground(_ image: CGImage) -> Bool {
        let size = 16
        guard let sample = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = sample.data else { return false }
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        sample.setFillColor(gray: 1, alpha: 1)
        sample.fill(rect)
        sample.draw(image, in: rect)
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: size * size)
        return withExtendedLifetime(sample) { pixels.filter { $0 < 115 }.count > pixels.count / 2 }
    }

    private static func textCopy(_ image: CGImage, invert: Bool, gray: Bool) -> CGImage? {
        let colorSpace = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        let alpha: CGImageAlphaInfo = gray ? .none : .premultipliedLast
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: 0, space: colorSpace, bitmapInfo: alpha.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.draw(image, in: bounds)
        if invert {
            ctx.setBlendMode(.difference)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(bounds)
        }
        return ctx.makeImage()
    }

    static func chatRegions(_ image: CGImage, lines: [CGRect], times: [CGRect] = [],
                            receipts: [CGRect] = [], protected: [CGRect] = []) -> [CGRect] {
        let (components, dividers) = contours(image, lines: lines, times: times)
        let labels = lines.map { line in
            guard let time = times.first(where: { $0.minX > line.minX && abs($0.maxX - line.maxX) < line.height * 0.3
                && abs($0.midY - line.midY) < line.height * 0.3 }) else { return line }
            return beforeTimestamp(line, time: time, components: components)
        }
        return ChatLayout(width: CGFloat(image.width), components: components, lines: labels,
                          dividers: dividers, times: times, height: CGFloat(image.height),
                          receipts: receipts, plainReply: { box, label, glyphs in
                              !protected.contains(where: box.union(label).intersects)
                                  && plainReply(in: image, box: box, label: label, glyphs: glyphs)
                          }).regions()
    }

    // Vision may group a name and timestamp into one line. Its word box is
    // approximate, so only split at a visible gap before smaller glyphs.
    private static func beforeTimestamp(_ line: CGRect, time: CGRect, components: [CGRect]) -> CGRect {
        var name = CGRect.null, clock = CGRect.null
        for glyph in components {
            let center = CGPoint(x: glyph.midX, y: glyph.midY)
            guard line.contains(center) else { continue }
            if time.contains(center) { clock = clock.union(glyph) } else { name = name.union(glyph) }
        }
        // A date plus a time can have descenders below the digits. Require
        // smaller lettering and a visible gap even for these longer labels.
        let heightLimit: CGFloat = time.width > line.height * 3 ? 0.72 : 0.62
        guard !name.isNull, !clock.isNull, clock.width >= time.width * 0.6,
              clock.height < line.height * heightLimit, name.height > clock.height * 1.15,
              (0.12...0.85).contains((clock.minX - name.maxX) / line.height) else { return line }
        return CGRect(x: line.minX, y: line.minY, width: name.maxX - line.minX, height: line.height)
    }

    // A badge, a thin frame or an adjacent bubble may have merged into
    // another contour. Recheck just this candidate before unmasking it.
    private static func plainReply(in image: CGImage, box: CGRect, label: CGRect, glyphs: CGRect) -> Bool {
        let area = box.union(label).insetBy(dx: -2, dy: -2).integral
        guard !Task.isCancelled, area.width <= 1024, area.height <= 1024,
              let crop = image.cropping(to: area), crop.width == Int(area.width), crop.height == Int(area.height)
        else { return false }
        let w = crop.width, h = crop.height
        typealias Pixel = SIMD4<UInt8>
        var pixels = [Pixel](repeating: .zero, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(crop, in: CGRect(origin: .zero, size: area.size))
            return true
        }
        guard drawn else { return false }
        let tile = box.offsetBy(dx: -area.minX, dy: -area.minY)
        // Recover the actual edge pixels. The contour may have been
        // measured on a smaller bitmap or widened to match another row.
        func color(_ x: Int, _ y: Int) -> Pixel { pixels[y * w + x] }
        let x = Int(tile.midX), y = Int(tile.midY)
        let outside = color(x, 0), fill = color(x, Int(tile.minY + tile.height / 8))
        let xs = (Int(tile.minX) - 2)..<w, ys = 0..<h
        guard fill != outside,
              let left = xs.first(where: { color($0, y) != outside }),
              let right = xs.last(where: { color($0, y) != outside }),
              let top = ys.first(where: { color(x, $0) != outside }),
              let bottom = ys.last(where: { color(x, $0) != outside }),
              color(left, y) == fill, color(right, y) == fill,
              color(x, top) == fill, color(x, bottom) == fill else { return false }
        // A badge breaks the symmetry of a rounded corner. Compare the
        // top and left strips with their opposites, tolerating antialiasing.
        let depth = Int(tile.height / 8)
        guard left > 0, right < w - 1, top > 0, bottom < h - 1,
              right - left >= depth * 2, bottom - top >= depth * 2 else { return false }
        let text = glyphs.offsetBy(dx: -area.minX, dy: -area.minY).integral
        var previous = x...x
        for py in ys {
            if Task.isCancelled { return false }
            // A tab attached to the outline can miss both center lines.
            func clear(_ col: Int) -> Bool { color(col, py) == outside }
            guard (top...bottom).contains(py) else {
                if !xs.allSatisfy(clear) { return false }
                continue
            }
            // A plain bubble has a continuous fill through its center.
            // A one-pixel stripe may disappear from the scaled contours,
            // and matching stripes on both edges can be symmetric.
            func background(_ col: Int) -> Bool { color(col, py) == fill }
            let span = left...right
            // A rounded corner can have several blended pixels in one row.
            // Each must still touch both solid colors across the diagonal.
            func corner(_ col: Int) -> Bool {
                if clear(col) { return true }
                guard span.contains(col) else { return false }
                let dx = col < x ? 1 : -1, dy = py < y ? 1 : -1
                guard color(col + dx, py + dy) == fill, color(col - dx, py - dy) == outside else { return false }
                let pixel = color(col, py)
                return (0..<4).allSatisfy {
                    (min(outside[$0], fill[$0])...max(outside[$0], fill[$0])).contains(pixel[$0])
                }
            }
            guard let start = span.first(where: background), let end = span.last(where: background),
                  start <= x, end >= x, (xs.lowerBound..<start).allSatisfy(corner),
                  ((end + 1)..<w).allSatisfy(corner), (start...end).allSatisfy({
                      background($0) || text.contains(CGPoint(x: $0, y: py))
                  }) else { return false }
            // Rounded corners widen toward the middle. A pair of opposite
            // edge decorations can be symmetric but cut back into the fill.
            let row = py - top
            if row <= (bottom - top) / 2 {
                guard start <= previous.lowerBound, end >= previous.upperBound else { return false }
            } else {
                guard start >= previous.lowerBound, end <= previous.upperBound else { return false }
            }
            previous = start...end
            let count = row < depth ? right - left + 1 : depth
            for col in 0..<count {
                let a = color(left + col, py), b = color(right - col, bottom - row)
                if a != b && (0..<4).contains(where: { abs(Int(a[$0]) - Int(b[$0])) > 6 }) { return false }
            }
        }
        // A separate bubble may fit inside the OCR box. Check for its
        // horizontal edges, even when individual letters touch.
        let r = label.offsetBy(dx: -area.minX, dy: -area.minY)
        let span = Int(r.midX - r.width / 4)...Int(r.midX + r.width / 4)
        func bar(_ v: CGFloat) -> Bool {
            let y = Int(v), pad = Int(r.height / 5)
            return (max(1, y - pad)...min(h - 1, y + pad)).contains { row in
                span.allSatisfy { color($0, row) != color($0, row - 1) }
            }
        }
        return !bar(r.minY) || !bar(r.maxY)
    }

    /// Trace local edges so the sidebar, chat pane and wallpaper need not share a background.
    /// A hollow avatar or outline is enough. Keep small components for unreadable nicknames.
    /// Bound the flood fill independently of Retina resolution.
    private static func contours(_ image: CGImage, lines: [CGRect], times: [CGRect])
        -> (components: [CGRect], dividers: [CGFloat]) {
        let scale = min(1, 1600 / CGFloat(max(image.width, image.height)))
        let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            let data = ctx.data else { return ([], []) }
        // Avoid a second, opaque halo beside the translucent window edge.
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        // A white bubble on a pale background can differ by just 13 levels,
        // split across two anti-aliased pixels.
        let colorTolerance = 6
        @inline(__always)
        func different(_ i: Int, _ j: Int, strong: Bool = false) -> Bool {
            let tolerance = strong ? 7 : colorTolerance
            return abs(Int(bytes[i]) - Int(bytes[j])) > tolerance
                || abs(Int(bytes[i+1]) - Int(bytes[j+1])) > tolerance
                || abs(Int(bytes[i+2]) - Int(bytes[j+2])) > tolerance
                || abs(Int(bytes[i+3]) - Int(bytes[j+3])) > 7
        }
        var active = [Bool](repeating: false, count: w * h)
        // Only continuous edges distinguish panes. Repeated aligned thumbnails also
        // create a lot of vertical edges, but with gaps between them.
        var runs = [Int](repeating: 0, count: w)
        var verticalSupport = [Int](repeating: 0, count: w)
        // Translucent panes can have the same opacity as a window shadow.
        // Look for opacity fading away from this edge, along its normal.
        enum Edge {
            case interior, divider, frame, corner, portrait
            var isContent: Bool { self == .interior || self == .portrait }
        }
        func isBlack(_ i: Int) -> Bool {
            bytes[4*i] == 0 && bytes[4*i + 1] == 0 && bytes[4*i + 2] == 0
        }
        func fades(_ i: Int, toward step: Int, available: Int, edge: Edge = .interior) -> Bool {
            let p = 4 * i
            let alpha = Int(bytes[p+3])
            if alpha < 8 { return true }
            guard alpha < 128 || edge == .frame else { return false }
            let black = isBlack(i)
            if !black && edge != .frame && edge != .corner { return false }
            let nearFrame = edge == .frame || edge == .divider
            // A single retained shadow pixel cannot show a fade. Color
            // requires frame evidence from the corners or paired margins.
            if available == 0 { return alpha < 128 && (edge == .frame || (black && edge == .divider)) }
            var distance = min(16, available)
            if edge == .frame || (edge == .corner && !black) {
                // A stripe farther out in the shadow can reverse the fade.
                // Sample the continuous part before the next sharp edge.
                // In a corner, do not cross the panel's own border to
                // infer a fade from a flat strip inside the window.
                for k in 1...distance where different(4 * (i + k * step), 4 * (i + (k - 1) * step)) {
                    if k == 1 && edge == .corner { return false }
                    if k > 1 { distance = k - 1 }
                    break
                }
            }
            let sample = 4 * (i + step * distance)
            let fade = alpha - Int(bytes[sample+3])
            // At a verified border, a tinted backing can raise total alpha
            // above half. The shadow alone may add at most half the remaining
            // opacity: (alpha - outer) / (255 - outer) <= 1/2.
            guard fade > (nearFrame ? 0 : 5), fade <= 255 - alpha else { return false }
            if black { return true }
            // Could another layer of shadow produce the inner pixel over
            // the outer one? Its opacity is fade / (255 - outerAlpha).
            // In premultiplied RGBA its added color must lie between zero
            // and that opacity. A dark shadow can dim a light backing.
            let remaining = 255 - Int(bytes[sample+3])
            let tolerance = colorTolerance * remaining
            for channel in 0..<3 {
                let added = Int(bytes[p + channel]) * remaining - Int(bytes[sample + channel]) * (255 - alpha)
                if added < -tolerance || added > 255 * fade + tolerance { return false }
            }
            return true
        }
        // Follow a margin to its first edge. A shadow on a tinted backing
        // gradually gains opacity. A flat, translucent title bar does not.
        typealias Margin = (fades: Bool, width: Int)
        func margin(from start: Int, toward direction: Int, limit: Int) -> Margin {
            let alpha = bytes[4*start+3]
            guard alpha < 128 else { return (false, 0) }
            var fades = alpha < 8
            for distance in 1..<(limit + 1) {
                let i = start + distance * direction
                if different(4 * i, 4 * (i - direction)) {
                    return (fades, distance)
                }
                if bytes[4*i+3] > alpha { fades = true }
            }
            return (fades, 0)
        }
        // On the short axis of a crop, shadow padding may exceed a tenth
        // of the remaining image.
        struct Margins {
            let leading: Int
            let trailing: Int
            var paired: Bool {
                min(leading, trailing) > 0 && abs(leading - trailing) <= 1
            }
        }
        func margins(length: Int, step: Int, across: Int, stride: Int, matching: Int = 0) -> Margins {
            // The short crop may retain more than a quarter of padding. Only
            // extend the search to match the margins of the intact axis.
            let limit = min((length - 1) / 2, max(length / 4, matching + 1))
            let start = (across / 2) * stride, end = start + (length - 1) * step
            // A tint or opacity change partway through the middle row can
            // look like the edge of the window. Ignore an isolated step in
            // a fading shadow only if both adjacent rows find the same edge
            // farther in. This keeps a narrow portrait on the seam intact.
            func measure(from origin: Int, toward direction: Int) -> Margin {
                let middle = margin(from: origin, toward: direction, limit: limit)
                guard step == 1, across >= 3, middle.fades, middle.width > 0 else { return middle }
                let seam = origin + middle.width * direction
                for i in [seam - stride, seam + stride] where different(4 * i, 4 * (i - direction)) {
                    return middle
                }
                let above = margin(from: origin - stride, toward: direction, limit: limit)
                let below = margin(from: origin + stride, toward: direction, limit: limit)
                guard above.fades, below.fades, above.width > middle.width, above.width == below.width else {
                    return middle
                }
                return above
            }
            let first = measure(from: start, toward: step)
            let last = measure(from: end, toward: -step)
            // Keep candidate rows even on a flat backing. A separate scan
            // across the image below must still confirm both boundaries.
            // Paired columns need a fade unless too thin to measure one.
            let pair = Margins(leading: first.width, trailing: last.width)
            let horizontal = step != 1
            if pair.paired && (horizontal || (first.fades && last.fades) || max(first.width, last.width) <= 2) {
                return pair
            }
            // A short gradient beside a lone pane is not a wide margin.
            func width(_ span: Int, from origin: Int, toward direction: Int) -> Int {
                if span > length / 4 && matching > 0 && abs(span - matching) <= 1 { return span }
                let alpha = bytes[4*origin+3]
                let halfway = origin + (span / 2) * direction
                return alpha < 8 || bytes[4*halfway+3] > alpha ? span : 0
            }
            return Margins(leading: width(first.width, from: start, toward: step),
                           trailing: width(last.width, from: end, toward: -step))
        }
        let xMargins: Margins, yMargins: Margins
        if w >= h {
            xMargins = margins(length: w, step: 1, across: h, stride: w)
            yMargins = margins(length: h, step: w, across: w, stride: 1,
                               matching: xMargins.paired ? xMargins.leading : 0)
        } else {
            yMargins = margins(length: h, step: w, across: w, stride: 1)
            xMargins = margins(length: w, step: 1, across: h, stride: w,
                               matching: yMargins.paired ? yMargins.leading : 0)
        }
        // A shadow gains opacity toward the window. A distinct fall in
        // opacity before the boundary can be the far side of an avatar.
        // Allow two steps of antialiasing at the alpha edge threshold.
        let alphaTolerance = 16
        func fallsInward(_ outer: UInt8, _ inner: UInt8) -> Bool {
            Int(outer) - Int(inner) > alphaTolerance
        }
        // The middle scan can pass above or below an offset portrait.
        // Check the sides of a wide crop for repeated edges, tolerating
        // small badges and the antialiased edge of the frame itself.
        func containsContent(width: Int, start: Int, step: Int) -> Bool {
            let span = width > 0 ? width : margin(from: (h / 2) * w + start, toward: step, limit: w / 4).width
            guard span > 1 else { return false }
            var rows = 0
            for y in 0..<h {
                let edge = y * w + start
                for x in 0..<(span - 1) {
                    let p = 4 * (edge + x * step) + 3
                    if fallsInward(bytes[p], bytes[p + 4 * step]) {
                        rows += 1
                        if rows > h / 12 { return true }
                        break
                    }
                }
            }
            return false
        }
        // The gap between a portrait and a reply separates their edges.
        // Check several rows because the reply can be offset and the
        // portrait may have rounded corners. Ignore stray text at the ends.
        func separateTiles() -> Bool {
            guard h > 4 else { return false }
            func vertical(_ x: Int, _ y: Int) -> Bool {
                let i = 4 * (x + w * y)
                return different(i, i - 4)
            }
            // An offset bubble can leave more than a quarter of the
            // crop empty. Measure the long edges through the middle of
            // the row. Several short strokes at the same height do not
            // establish a continuous edge.
            func crosses(_ column: Int, _ y: Int) -> Bool {
                let i = 4 * (column + w * y)
                return different(i, i - 4 * w)
            }
            let middle = (w / 4)...(w - w / 4)
            let limit = (h - 1) / 2
            // Use the boundary closest to the middle row. A shorter
            // bubble above or below it may leave a second, partial edge.
            func boundary(from start: Int, toward step: Int) -> Int {
                for offset in (1...limit).reversed() {
                    let y = start + step * offset
                    if middle.allSatisfy({ crosses($0, y) }) { return y }
                }
                return start
            }
            let top = boundary(from: 0, toward: 1)
            let bottom = boundary(from: h, toward: -1)
            func openColumn(_ x: Int) -> Bool {
                !(max(1, top)...min(h - 1, bottom)).contains { crosses(x, $0) }
            }
            // Contacts in a list can also leave open columns, but their
            // edges repeat. Ignore short strokes when counting runs.
            func repeated(_ x: Int) -> Bool {
                let threshold = max(8, h / 16)
                var length = 0, last = -1
                for y in top..<bottom {
                    length = vertical(x, y) ? length + 1 : 0
                    guard length >= threshold else { continue }
                    if last >= 0 && y - last > threshold * 2 {
                        // Two avatars can also appear on an otherwise open
                        // background. A pane must continue between them.
                        guard xMargins.paired else { return true }
                        let span = (last - threshold + 1)...y
                        return span.allSatisfy { vertical(xMargins.leading, $0) }
                            || span.allSatisfy { vertical(w - xMargins.trailing, $0) }
                    }
                    last = y
                }
                return false
            }
            // An offset portrait can fall outside the middle scan.
            // A longer margin may reach its reply on the opposite side.
            let inset = min(xMargins.leading, xMargins.trailing)
            var found = false
            for y in [h / 2, h / 3, h - h / 3] {
                var previous = 0
                for x in 1..<w where vertical(x, y) {
                    defer { previous = x }
                    guard previous > inset, x < w - inset, x - previous > 1,
                          (previous + 1..<x).contains(where: openColumn) else { continue }
                    if repeated(previous) || repeated(x) { return false }
                    found = true
                }
            }
            return found
        }
        let openRow = w > h && separateTiles()
        let plausibleFrame = h >= w ||
            (!openRow
              && !containsContent(width: xMargins.leading, start: 0, step: 1)
              && !containsContent(width: xMargins.trailing, start: w - 1, step: -1))
        let cornerWidth = 4
        // A weak fade alone can be part of a rounded avatar on a dark pane.
        // Scan the central half of a column, clear of rounded corners.
        // A long bubble may span the middle of a horizontal strip. Look
        // farther along rows so the gap next to its portrait is visible.
        func frameEdges(length: Int, step: Int, across: Int, stride: Int,
                        padding: Margins, ends: Margins, checkCorners: Bool = true) -> [Edge] {
            let span = across - ends.leading - ends.trailing
            let horizontal = step != 1
            let inset = horizontal ? min(span / 8, length / 4) : span / 4
            let middle = (ends.leading + inset)...(ends.leading + span - 1 - inset)
            guard length >= 10 else { return Array(repeating: .interior, count: length) }
            let leading = max(length / 10, padding.leading + 1)
            let trailing = max(length / 10, padding.trailing + 1)
            // Cropping both ends removes the corners. Two matching outer
            // margins still distinguish the frame from a lone pane divider.
            // When both axes have padding but the horizontal edges stop
            // at a gap, the sides may be a portrait and a message as well.
            let paired = padding.paired && plausibleFrame
                && (horizontal || checkCorners || ends.leading == 0 || ends.trailing == 0)

            var result: [Edge] = (0..<length).map { offset in
                guard offset > 0, offset <= leading || length - offset <= trailing else { return .interior }
                let fromStart = offset <= length / 2
                let boundary = fromStart ? padding.leading : length - padding.trailing
                let first = offset * step
                let last = first + (across - 1) * stride
                // Near the measured frame, two pixels of antialiasing can
                // hide the seam between a translucent pane and its shadow.
                // Only use weaker contrast if the shadow fades outside it.
                let distance = fromStart ? offset : length - offset
                let aligned = plausibleFrame && ends.paired && abs(distance - ends.leading) <= 1
                let outward = fromStart ? -step : step
                let anchor = first + (across / 2) * stride + (fromStart ? -step : 0)
                let fading = distance > 2 && (aligned || (paired && abs(offset - boundary) <= 1))
                    && fallsInward(bytes[4 * (anchor + outward) + 3],
                                   bytes[4 * (anchor + outward * min(distance - 1, 16)) + 3])
                // Do not let a faint stretch of background between the
                // portrait and its message join two separate horizontal edges.
                lazy var betweenEdges: Range<Int> = {
                    let inside = fromStart ? first + step : first - 2 * step
                    func vertical(_ x: Int) -> Bool {
                        let i = inside + x * stride
                        return x > 0 && different(4 * i, 4 * (i - stride))
                    }
                    guard let start = middle.first(where: vertical), let end = middle.last(where: vertical) else {
                        return 0..<0
                    }
                    // A single blended column is still one vertical edge.
                    return min(start + 1, end)..<end
                }()
                // A bright band can start before the window, but the real
                // seam will still line up with the opposite side.
                let near = abs(offset - boundary) <= 1
                lazy var supportedRow: Bool = {
                    guard aligned else { return false }
                    if near && padding.paired { return true }
                    let depth = fromStart ? padding.leading : padding.trailing
                    let opposite = fromStart ? padding.trailing : padding.leading
                    return depth > 0 && distance + 1 >= depth && abs(distance - opposite) <= 1
                        && (near || different(4 * anchor, 4 * (anchor - outward)))
                }()
                func hasEdge(_ position: Int) -> Bool {
                    let sample = first + position * stride
                    if different(4 * sample, 4 * (sample - step)) { return true }
                    guard (paired && offset == boundary) || fading,
                          !horizontal || (supportedRow && !betweenEdges.contains(position)) else { return false }
                    let outside = fromStart ? sample - step : sample
                    let inside = outside - 2 * outward
                    // A linear gradient can reach the weak seam threshold
                    // over two pixels without a boundary between them.
                    if horizontal ? near : (!fading && !checkCorners) {
                        let center = outside - outward
                        if (0..<4).allSatisfy({ channel in
                            let first = Int(bytes[4 * outside + channel])
                            let last = Int(bytes[4 * inside + channel])
                            let middle = Int(bytes[4 * center + channel])
                            guard abs(first + last - 2 * middle) <= 2 else { return false }
                            return !horizontal || abs(middle + Int(bytes[4 * (inside - outward) + channel]) - 2 * last) <= 1
                        }) { return false }
                    }
                    guard fading else { return different(4 * outside, 4 * inside) }
                    return (0..<4).contains { channel in
                        let value = Int(bytes[4 * inside + channel])
                        return abs(Int(bytes[4 * outside + channel]) - value) > colorTolerance / 2
                            || abs(Int(bytes[4 * (outside + outward) + channel]) - value) > colorTolerance / 2
                    }
                }
                // Badges can interrupt a vertical border. A single open
                // column can separate a long message from its portrait.
                var allowedGaps = horizontal ? 0 : span / 40
                for position in middle where !hasEdge(position) {
                    guard allowedGaps > 0 else { return .interior }
                    allowedGaps -= 1
                }
                // Extend a continuous row to any content near the cut,
                // including a small translucent sliver of a portrait.
                if horizontal {
                    func opacity(_ position: Int) -> UInt8 {
                        let i = first + position * stride
                        return max(bytes[4 * i + 3], bytes[4 * (i - step) + 3])
                    }
                    func hasContent(_ position: Int) -> Bool {
                        let alpha = opacity(position)
                        let inward = position < across / 2 ? 1 : -1
                        if alpha >= 128 { return true }
                        // Ignore isolated bright pixels in a rounded corner.
                        let outside = position - 2 * inward
                        guard (0..<across).contains(outside) else { return false }
                        let tile = min(alpha, opacity(outside), opacity(position - inward))
                        return fallsInward(tile, max(opacity(position + inward), opacity(position + 2 * inward)))
                    }
                    if let start = (0..<middle.lowerBound).first(where: hasContent),
                       !(start..<middle.lowerBound).allSatisfy(hasEdge) { return .interior }
                    if let end = ((middle.upperBound + 1)..<across).last(where: hasContent),
                       !((middle.upperBound + 1)...end).allSatisfy(hasEdge) { return .interior }
                }
                if paired && abs(offset - boundary) <= 1 { return .frame }
                // Only trust a vertical edge away from matching margins
                // when a horizontal frame supports the corner as well.
                guard plausibleFrame && checkCorners else { return .divider }
                // An exposed portrait beside the cut is not a fading corner.
                if !horizontal && (fromStart ? padding.leading : padding.trailing) == 0 {
                    let outside = (fromStart ? 0 : length - 1) * step
                    if middle.contains(where: { bytes[4 * (outside + $0 * stride) + 3] >= 128 }) { return .divider }
                }
                // A divider can disappear under a title bar. Check the outer
                // side of the frame for a shadow fading around a corner.
                func hasMargin(_ i: Int, inward: Int) -> Bool {
                    guard !different(4 * i, 4 * (i - step)) else { return false }
                    let outer = offset <= length / 2 ? i - step : i
                    return margin(from: outer, toward: inward, limit: across / 4).fades
                }
                return hasMargin(first, inward: stride) || hasMargin(last, inward: -stride) ? .frame : .divider
            }
            // A steep shadow can reach the edge threshold before the frame.
            // After cropping both ends, require a second continuous edge
            // at the same distance from the opposite side.
            if paired && !horizontal && !checkCorners {
                for i in 1..<length where result[i] == .divider && result[length - i] != .interior {
                    result[i] = .frame
                }
            }
            if !horizontal {
                // A narrow portrait can cover most of a short crop. At the
                // measured seam, look for a rise in opacity followed by a
                // return to the same translucent background. Start one pixel
                // outside the seam to allow for a blended edge.
                func crossesPortrait(depth: Int, outward: Int) -> Bool {
                    guard depth > 0, span >= 4 else { return false }
                    let start = (outward < 0 ? depth : length - depth - 1) + (depth > 1 ? outward : 0)
                    let limit = min(span / 4, abs(length / 2 - start))
                    func crosses(_ y: Int) -> Bool {
                        let i = start + y * stride
                        let outside = bytes[4 * (i + outward) + 3]
                        var peak = bytes[4 * i + 3]
                        for k in 1..<(limit + 1) {
                            let alpha = bytes[4 * (i - k * outward) + 3]
                            if fallsInward(peak, outside) && fallsInward(peak, alpha)
                                && abs(Int(alpha) - Int(outside)) <= alphaTolerance { return true }
                            if k <= cornerWidth { peak = max(peak, alpha) }
                            if k == cornerWidth && !fallsInward(peak, outside) { return false }
                        }
                        return false
                    }
                    // Separate list rows cannot contribute to a single run.
                    var run = 0
                    for y in ends.leading..<(across - ends.trailing) {
                        run = crosses(y) ? run + 1 : 0
                        if run * 3 >= span { return true }
                    }
                    return false
                }
                lazy var leftPortrait = crossesPortrait(depth: padding.leading, outward: -1)
                lazy var rightPortrait = crossesPortrait(depth: padding.trailing, outward: 1)
                for offset in result.indices where result[offset] == .frame {
                    let fromStart = offset <= length / 2
                    let outward = fromStart ? -1 : 1
                    // A portrait can cover the entire middle of a short
                    // crop. Follow the measured side past the portrait,
                    // allowing for one column of blending.
                    let depth = fromStart ? padding.leading : padding.trailing
                    let boundary = fromStart ? depth : length - depth
                    let column = depth > 0 && abs(offset - boundary) <= 1 ? boundary : offset
                    let border = column + (fromStart ? 0 : -1)
                    let inside = border - outward * cornerWidth
                    let center = length / 2
                    let first = ends.leading, last = across - ends.trailing - 1
                    var wasDirect: Bool?
                    var gaps = 0, startsAtEdge = false
                    var top: Int?, bottom: Int?
                    for y in first...last {
                        let i = border + y * stride
                        let direct = different(4 * i, 4 * (i + outward))
                        guard direct || different(4 * i, 4 * (i - outward)) else {
                            wasDirect = nil
                            gaps += 1
                            continue
                        }
                        if y == first { startsAtEdge = true }
                        // At a rounded corner the edge moves inward near
                        // the cut. Follow the shift on adjacent rows only.
                        let shifted = wasDirect == !direct
                        wasDirect = direct
                        guard shifted, direct ? y <= middle.lowerBound : y >= middle.upperBound else { continue }
                        let row = direct ? y - 1 : y
                        // The window continues across the row beyond the
                        // corner strip. A speck or a short stroke does not.
                        let turn = border + row * stride
                        guard different(4 * turn, 4 * (inside + row * stride)),
                              different(4 * turn, 4 * (center + row * stride)) else { continue }
                        if direct { top = row } else if bottom == nil { bottom = row }
                    }
                    if gaps > 0, abs(offset - boundary) <= 1, fromStart ? leftPortrait : rightPortrait {
                        // Keep the side for contour recovery, without
                        // suppressing edges as part of a window shadow.
                        result[offset] = .portrait
                        continue
                    }
                    // A few missing rows are common near antialiased
                    // corners. An interrupted side must still cover most
                    // of the height, with a real turn at each open end.
                    let endsAtEdge = wasDirect != nil
                    let interrupted = gaps > span / 16
                    guard interrupted || (!startsAtEdge && !endsAtEdge) else { continue }
                    if gaps > span / 2 || (startsAtEdge && endsAtEdge) {
                        result[offset] = .interior
                        continue
                    }
                    func corner(_ row: Int?, fromTop: Bool) -> (across: Bool, mirrored: Bool) {
                        guard let row else { return (false, false) }
                        func crosses(_ x: Int, to stop: Int) -> Bool {
                            (min(row, stop)..<max(row, stop)).contains { y in
                                let j = x + y * stride
                                return different(4 * j, 4 * (j + stride))
                            }
                        }
                        let end = fromTop ? first : last
                        guard crosses(inside, to: end) else { return (false, false) }
                        let limit = fromTop ? 0 : across - 1
                        let full = crosses(center, to: limit)
                        // A crop can remove the horizontal frame but leave
                        // both rounded ends. Check the opposite corner and
                        // the shadow along and across the two side margins.
                        let otherDepth = fromStart ? padding.trailing : padding.leading
                        let other = fromStart ? length - 1 - otherDepth : otherDepth
                        func shadow(at x: Int, outward: Int, depth: Int) -> Bool {
                            let mid = x + (across / 2) * stride
                            let fall = Int(bytes[4 * mid + 3]) - Int(bytes[4 * (x + limit * stride) + 3])
                            return fall > colorTolerance
                                && fades(mid, toward: outward, available: depth - 1, edge: .frame)
                        }
                        guard paired, abs(offset - boundary) <= 1, min(depth, otherDepth) > 1,
                              (fromTop ? ends.trailing : ends.leading) == 0,
                              shadow(at: border + outward, outward: outward, depth: depth),
                              shadow(at: other - outward, outward: -outward, depth: otherDepth)
                        else { return (full, false) }
                        return (full, crosses(other + outward * cornerWidth, to: end))
                    }
                    let upper = corner(top, fromTop: true)
                    let lower = corner(bottom, fromTop: false)
                    if !interrupted {
                        // One full turn suffices for short gaps. Without
                        // either horizontal edge require all four corners.
                        if !upper.across && !lower.across && !(upper.mirrored && lower.mirrored) {
                            result[offset] = .interior
                        }
                        continue
                    }
                    // A title bar can turn just like the window itself.
                    // Require a fade at each open end across longer breaks.
                    func outsideAlpha(_ y: Int) -> Int {
                        Int(bytes[4 * (border + outward + y * stride) + 3])
                    }
                    // A very broad shadow may already have faded at the
                    // quarter mark of a short crop. Keep the full turn check.
                    let fadesAbove = outsideAlpha(middle.lowerBound) - outsideAlpha(0) > colorTolerance
                    let fadesBelow = outsideAlpha(middle.upperBound) - outsideAlpha(across - 1) > colorTolerance
                    if (!startsAtEdge && !(upper.across && (fadesAbove || upper.mirrored)))
                        || (!endsAtEdge && !(lower.across && (fadesBelow || lower.mirrored))) {
                        result[offset] = .interior
                    }
                }
            }
            // A rounded frame can still meet the avatar just inside the
            // straight edge. Require a stronger fade on this narrow strip.
            for index in result.indices where result[index] == .frame {
                let inward = index <= length / 2 ? 1 : -1
                // Downsampling also blends one pixel outside the frame. A
                // change in shadow color can join it into a false portrait.
                let outside = index - inward
                if result.indices.contains(outside), result[outside] == .interior { result[outside] = .corner }
                for k in 1...cornerWidth {
                    let inside = index + k * inward
                    guard result.indices.contains(inside), result[inside] == .interior else { break }
                    result[inside] = .corner
                }
            }
            return result
        }
        let frameRows = frameEdges(length: h, step: w, across: w, stride: 1, padding: yMargins, ends: xMargins)
        let frameColumns = frameEdges(length: w, step: 1, across: h, stride: w, padding: xMargins, ends: yMargins,
                                      checkCorners: frameRows.contains(.frame))
        // Portraits can cover the midpoint of a flat pane. Check its first
        // two columns along the seam. The central half, away from rounded
        // corners, also distinguishes a solid black edge from separate tiles.
        typealias Side = (depth: Int, flat: Bool, continuous: Bool)
        func side(_ depth: Int, from start: Int, inward: Int) -> Side {
            guard depth > 0 else { return (0, false, false) }
            let middle = (h / 4)...(h * 3 / 4)
            var gaps = 0, run = 0, flat = false
            for y in 0..<h {
                let i = y * w + start + depth * inward
                if different(4 * i, 4 * (i + inward)) {
                    run = 0
                    continue
                }
                if middle.contains(y) { gaps += 1 }
                run = different(4 * i, 4 * (i - inward)) ? run + 1 : 0
                if run >= 3 { flat = true }
            }
            return (depth, flat, gaps <= middle.count / 20)
        }
        let left = side(xMargins.leading, from: 0, inward: 1)
        let right = side(xMargins.trailing, from: w - 1, inward: -1)
        func shadowEdge(_ i: Int, step: Int, offset: Int, length: Int, edge: Edge, crossing: Bool = true) -> Bool {
            guard offset > 0, bytes[4*i+3] < 255 || bytes[4*(i-step)+3] < 255 else { return false }
            // A shadow fades toward the nearest edge of the screenshot.
            // A rounded corner may cover two pixels after downscaling.
            let leading = offset <= length / 2
            let outer = leading ? i - step : i
            let direction = leading ? -step : step
            let remaining = leading ? offset - 1 : length - 1 - offset
            var kind = edge
            // A stripe before the side margins reach the window does
            // not establish a rounded corner on its own.
            if step != 1 && edge == .corner && !yMargins.paired {
                let margin = leading ? yMargins.leading : yMargins.trailing
                if margin > 0 && remaining > margin && remaining < min(left.depth, right.depth) { kind = .interior }
            }
            let side = leading ? left : right
            if step == 1 && !edge.isContent && side.depth > 0 && remaining >= side.depth {
                guard crossing else { return false }
                // A steep fade can reach the RGB threshold before the
                // frame. A continuous edge needs a stronger step than a
                // possible corner, which can be part of a portrait.
                let gap = remaining - side.depth
                let seam = outer + gap * direction
                let outside = seam + direction
                if different(4 * seam, 4 * outside, strong: edge != .corner) {
                    if gap == 0 && isBlack(outside) {
                        kind = side.continuous ? .divider : .interior
                    } else if gap > 0 || side.flat || edge == .corner { kind = .interior }
                }
            }
            return fades(outer, toward: direction, available: remaining, edge: kind)
                || (remaining > 0 && fades(outer + direction, toward: direction,
                                          available: remaining - 1, edge: kind))
        }
        // A divider can be visible on either side of a transparent panel.
        // Count active pixels as usual. Only let a verified window frame
        // contribute additional rows hidden by a horizontal shadow.
        func supportsFrame(_ i: Int, x: Int, suppressed: Bool) -> Bool {
            guard frameColumns[x] == .frame else { return false }
            if !suppressed { return true }
            let leading = x <= w / 2
            let depth = leading ? left.depth : right.depth
            let gap = (leading ? x : w - x) - depth
            // Downsampling a tinted seam can leave two adjacent columns.
            return depth > 0 && (gap == 0 || (gap == 1 && !isBlack(leading ? i - 2 : i + 1)))
        }
        var columnSupport = [Int](repeating: 0, count: w)
        var firstVisible = h, lastVisible = -1
        for y in 0..<h {
            if Task.isCancelled { return ([], []) }
            for x in 0..<w {
                let i = y * w + x
                if lastVisible != y && !fades(i, toward: y < h / 2 ? -w : w, available: min(y, h-1-y)) {
                    firstVisible = min(firstVisible, y)
                    lastVisible = y
                }
                let vertical = x > 0 && different(4*i, 4*i-4)
                let horizontal = y > 0 && different(4*i, 4*(i-w))
                if !vertical && !horizontal {
                    runs[x] = 0
                    continue
                }
                // Keep the opacity edge as pane evidence, but don't join
                // cropped portraits to the window's rounded corners or shadow.
                // A portrait crossing the frame can leave a perpendicular
                // edge alone after downsampling. Test that point as well.
                let alphaEdge = (vertical || (horizontal && frameColumns[x] == .frame))
                    && shadowEdge(i, step: 1, offset: x, length: w, edge: frameColumns[x], crossing: vertical)
                let alphaRow = (horizontal || (vertical && frameRows[y] == .frame))
                    && shadowEdge(i, step: w, offset: y, length: h, edge: frameRows[y])
                active[i] = (vertical || horizontal) && !alphaEdge && !alphaRow
                if active[i] || (vertical && supportsFrame(i, x: x, suppressed: alphaEdge)) {
                    columnSupport[x] += 1
                }
                runs[x] = vertical && (!horizontal || alphaEdge) ? runs[x] + 1 : 0
                verticalSupport[x] = max(verticalSupport[x], runs[x])
            }
        }
        // The divider and a selected row can outline the whole contact
        // pane. Measure full height without the transparent window padding.
        let visibleHeight = lastVisible < firstVisible ? h : lastVisible - firstVisible + 1

        // A flat translucent strip has no shadow fade. It can be paired
        // with the opposite margin or extend beyond the outer tenth.
        func flatMargin(from x: Int, toward step: Int) -> Int {
            let start = (h / 2) * w + x
            let strip = margin(from: start, toward: step, limit: w / 4)
            guard strip.width > 0 else { return 0 }
            let last = start + (strip.width - 1) * step
            return !strip.fades || bytes[4 * last + 3] < 8 ? strip.width : 0
        }
        let flatLeft = flatMargin(from: 0, toward: 1)
        let flatRight = w - flatMargin(from: w - 1, toward: -1)
        // A real shadow may also meet a cropped contact list. Require two
        // distinct portraits at the seam, each followed by a name and preview.
        func repeatedContacts(_ x: Int, samples: [Int], base: Int) -> Bool {
            var first: (width: Int, height: Int, label: CGFloat)?
            var rows = 0
            var top = 0
            for end in 0...h {
                if end < h && samples[end] > base + 8 { continue }
                defer { top = end + 1 }
                let height = end - top
                guard height >= 15, height <= w / 4 else { continue }
                // The opacity must fall back to the pane before the text.
                // A highlighted row or a title bar continues across it.
                let middle = (top + end) / 2
                guard let width = (1...height).first(where: {
                    Int(bytes[4 * (middle * w + x + $0) + 3]) <= base + 8
                }) else { continue }
                // Detaching affects the entire column. Even one rounded
                // scroll thumb or mismatched row makes the edge ambiguous.
                guard samples[middle] >= base + 14, CGFloat(width + 1) >= CGFloat(height) * 0.12 else { return false }
                if width * 4 < height,
                   [top, end - 1].allSatisfy({ samples[$0] + 1 < Int(bytes[4 * ($0 * w + x + 1) + 3]) }) {
                    return false
                }
                let side = CGFloat(height) / scale
                let y = CGFloat(top) / scale, right = CGFloat(x + width) / scale
                let labels = lines.filter {
                    (0...side).contains($0.minX - right) && (0...side).contains($0.midY - y)
                        && $0.height > side * 0.16 && $0.height < side * 0.74
                }
                guard let name = labels.min(by: { $0.midY < $1.midY }), name.midY < y + side * 0.35,
                      labels.contains(where: {
                          $0.minY > name.maxY && $0.midY >= y + side * 0.6 && abs($0.minX - name.minX) < side * 0.25
                      }) else { return false }
                if let first {
                    guard abs(first.width - width) <= 1, abs(first.height - height) <= 1,
                          abs(first.label - name.minX) < side * 0.25 else { return false }
                } else {
                    first = (width, height, name.minX)
                }
                rows += 1
            }
            return rows >= 2
        }
        // A translucent divider can be flush with a portrait. Measure
        // the background along the seam before detaching that column.
        func detachPane(_ x: Int, boundary: Bool) -> Bool {
            let paired = boundary && !openRow && frameColumns[x] == .frame
            let beyond = x > w / 10 && x < w - w / 10 && verticalSupport[x] > h / 3
            let flat = (x == flatLeft || x == flatRight) && (paired || (beyond && frameColumns[x] == .interior))
            let pane = frameColumns[x] == .divider || flat
            let contactEdge = lines.count >= 4 && x <= w / 4 && (x == flatLeft || x == xMargins.leading)
            guard x > 0, pane || contactEdge else { return false }
            let leading = x <= w / 2
            var levels = [Int](repeating: 0, count: 256)
            let samples = stride(from: x, to: active.count, by: w).map { i -> Int in
                let outside = leading ? i - 1 : i
                guard bytes[4 * outside + 3] < 255, different(4 * i, 4 * (i - 1)) else { return -1 }
                let alpha = Int(bytes[4 * (leading ? i : i - 1) + 3])
                levels[alpha] += 1
                return alpha
            }
            // Rounding can split the background between adjacent levels.
            guard let base = (0..<255).first(where: { levels[$0] > 0 && levels[$0] + levels[$0 + 1] > h / 3 })
            else { return false }
            // A translucent bar can raise either end of an empty pane.
            func backgroundOrSolid(_ alpha: Int) -> Bool { alpha <= base + 1 || alpha == 255 }
            guard let first = samples.firstIndex(where: backgroundOrSolid),
                  let last = samples.lastIndex(where: backgroundOrSolid) else { return false }
            if !pane || !samples[first...last].contains(where: { $0 >= base + 14 }) {
                guard contactEdge, repeatedContacts(x, samples: samples, base: base) else { return false }
            }
            // A translucent portrait can also meet the top or bottom crop.
            // Suppress raised ends only when the bar continues into the pane.
            func crossesPane(_ y: Int) -> Bool {
                guard y > 0, y < h else { return false }
                let i = 4 * (y * w + x + (leading ? w / 4 : -w / 4))
                return different(i, i - 4 * w)
            }
            let start = crossesPane(first) ? first : 0
            let end = crossesPane(last + 1) ? last : h - 1
            var previous = false
            for (y, alpha) in samples.enumerated() {
                let i = y * w + x
                // Isolated pixels already belong to detached outlines.
                let isolated = active[i] && !previous && (y + 1 == h || !active[i + w])
                previous = active[i]
                if isolated { continue }
                active[i] = alpha > base + 8 && (start...end).contains(y)
                // A second shadow sample can erase the adjoining
                // antialiased edge on a completely clear backing.
                let next = i + (leading ? 1 : -1)
                if active[i], bytes[4 * (leading ? i - 1 : i) + 3] < 8,
                   different(4 * next, 4 * (next - 1)) {
                    active[next] = true
                }
            }
            return true
        }
        var dividers = [Int]()
        var trailingPane: Int?
        var clippedRow = openRow && xMargins.paired
        for x in verticalSupport.indices {
            let boundary = xMargins.paired && (x == xMargins.leading || x == w - xMargins.trailing)
            if detachPane(x, boundary: boundary) {
                dividers.append(x)
                // The outline on the right includes one pixel outside the tile.
                if x > w / 2 {
                    trailingPane = x
                    dividers.append(x + 1)
                }
                if boundary { clippedRow = false }
                continue
            }
            // A translucent sidebar can match the shadow between portraits.
            // A shorter run counts only at a confirmed, paired frame boundary.
            guard verticalSupport[x] > h / 3 || (boundary && frameColumns[x] == .frame && verticalSupport[x] > h / 16)
            else { continue }
            dividers.append(x)
            guard x < w / 10 || x > 9 * w / 10 else { continue }
            // Disconnected strokes can add up to a full column. Keep
            // both margins and the entry edge of each separate tile.
            if openRow, xMargins.paired, verticalSupport[x] + 1 < h * 9 / 10 {
                let mid = 4 * ((h / 2) * w + x) + 3
                if boundary || bytes[mid] > bytes[mid - 4] { continue }
            }
            let border = frameColumns[x] == .frame && verticalSupport[x] >= h * 9 / 10
            if border || columnSupport[x] >= h * 9 / 10 {
                for i in stride(from: x, to: active.count, by: w) { active[i] = false }
            }
        }
        let componentHeightLimit = visibleHeight * 9 / 10
        // A cropped portrait can lose its straight side and the pixels
        // along a rounded end when both look like the window frame.
        // Follow the contour through the strip suppressed at the corner.
        func restoreSide(_ side: inout Int, from top: inout Int, to bottom: inout Int) {
            let outward = side < w / 2 ? -1 : 1
            func vertical(_ x: Int, _ y: Int) -> Bool {
                guard (0..<h).contains(y) else { return false }
                let i = 4 * (y * w + x)
                return different(i, i - 4)
            }
            let margin = outward < 0 ? xMargins.leading : w - xMargins.trailing
            var restored: (x: Int, first: Int, last: Int)?
            // Include the blended pixel on either side of the measured seam.
            for distance in 1...(cornerWidth + 2) {
                let x = side + distance * outward
                guard x > 0, x < w else { break }
                if frameColumns[x] == .corner { continue }
                guard frameColumns[x] == .frame || frameColumns[x] == .portrait else { break }
                // A portrait edge survives the shadow pass. Only restore
                // it across a column cut by the divider pass above.
                if frameColumns[x] == .portrait && columnSupport[side + outward] < h * 9 / 10 { break }
                var first = top, end = bottom
                while top - first < cornerWidth && vertical(x, first - 1) { first -= 1 }
                while end - bottom < cornerWidth && vertical(x, end) { end += 1 }
                let last = min(end, h - 1)
                let rows = top..<bottom
                let height = last - first + 1
                // A stroke can have two parallel edges. Away from the
                // measured margin, reject an inner line longer than the
                // component. A horizontal stripe may interrupt both edges.
                let stroke = verticalSupport[x] * 4 >= rows.count
                    && (x == margin || verticalSupport[x - outward] <= height)
                guard !vertical(x, first - 1), !vertical(x, end), height < componentHeightLimit,
                      rows.contains(where: { vertical(x, $0) && (stroke || !vertical(x - outward, $0)) })
                else { continue }
                restored = (x, first, last)
            }
            if let restored { (side, top, bottom) = restored }
        }
        // An unread count can join the portrait outline at its upper right.
        // Recover the two straight sides away from that corner, including
        // when the opposite side of the portrait is outside the crop.
        let edges = active
        func portraitCorner(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> (Int, Int) {
            let height = y1 - y0 + 1
            guard height >= 15, (height / 3...height * 6).contains(x1 - x0),
                  let right = (x0...x1).last(where: { edges[(y0 + height * 2 / 3) * w + $0] }),
                  x1 - right >= 2, edges[(y0 + height * 3 / 4) * w + right],
                  let top = (y0...y1).first(where: { edges[$0 * w + (x0 + right) / 2] }),
                  (2...height / 4).contains(top - y0),
                  (height / 4...y1 - top + 3).contains(right - x0),
                  edges[top * w + x0 + (right - x0) / 3],
                  (right...min(x1, right + height / 6)).contains(where: { edges[y0 * w + $0] })
            else { return (x1, y0) }
            // A character's strokes can have the same silhouette at small sizes.
            let center = CGPoint(x: CGFloat(x0 + right) / (2 * scale), y: CGFloat(top + y1) / (2 * scale))
            if lines.contains(where: { $0.contains(center) && $0.height * scale >= CGFloat(height) * 0.72 }) {
                return (x1, y0)
            }
            // Downsampling can join the badge to the first letters. Retrace
            // those pixels independently, below the peak we just visited.
            if x1 - right > height / 3 {
                for y in top...y1 {
                    for x in (right + 2)...x1 where edges[y * w + x] { active[y * w + x] = true }
                }
            }
            return (right, top)
        }
        var cut: CGRect?
        var boxes: [CGRect] = []
        var wide: [CGRect] = []
        var stack: [Int] = []
        for start in active.indices where active[start] {
            if Task.isCancelled { return ([], []) }
            stack.append(start)
            active[start] = false
            var x0 = w, x1 = 0, y0 = h, y1 = 0, count = 0
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                x0 = min(x0, x); x1 = max(x1, x)
                y0 = min(y0, y); y1 = max(y1, y)
                count += 1
                func visit(_ j: Int) {
                    if active[j] { active[j] = false; stack.append(j) }
                }
                if x > 0 { visit(i-1) }
                if x+1 < w { visit(i+1) }
                if y > 0 {
                    visit(i-w)
                    if x > 0 { visit(i-w-1) }
                    if x+1 < w { visit(i-w+1) }
                }
                if y+1 < h {
                    visit(i+w)
                    if x > 0 { visit(i+w-1) }
                    if x+1 < w { visit(i+w+1) }
                }
            }
            (x1, y0) = portraitCorner(x0, y0, x1, y1)
            if x1 - x0 < y1 - y0 {
                if x1 < w / 2 { restoreSide(&x0, from: &y0, to: &y1) }
                if x0 > w / 2 { restoreSide(&x1, from: &y0, to: &y1) }
            }
            let dx = x1-x0+1, dy = y1-y0+1
            guard dx >= 2, dy >= 3, count >= 8, dy < componentHeightLimit else { continue }
            // A scroll thumb fades at both ends. Allow one level of
            // rounding in alpha and the corresponding premultiplied color.
            func reachesCut(_ y: Int, aligned: Bool) -> Bool {
                let i = 4 * (y * w + x1) - 1
                let delta = Int(bytes[i]) - Int(bytes[i - 4])
                if delta > 0 || bytes[i] == 255 { return true }
                guard aligned || !yMargins.paired else { return false }
                return delta >= -1 && (1...3).allSatisfy {
                    Int(bytes[i - $0]) - Int(bytes[i - 4 - $0]) >= delta
                }
            }
            // A detached portrait can share the last divider with a thumb.
            // Check each narrow outline separately, including the solid center.
            if dx * 4 < dy, x1 == trailingPane {
                let middle = 4 * ((y0 + y1) / 2 * w + x1) - 1
                if bytes[middle] < 255, !reachesCut(y0, aligned: true),
                   !reachesCut(y1 - 1, aligned: true) { continue }
            }
            let box = CGRect(x: CGFloat(x0) / scale, y: CGFloat(y0) / scale,
                             width: CGFloat(dx) / scale, height: CGFloat(dy) / scale)
            if dx >= w * 9 / 10 {
                // A single message can fill a short crop. Set aside interior frames
                // until the sender and the text inside them can be checked together.
                if x0 > 0, x1 < w - 1, y0 > 0, y1 < h - 1, dy > visibleHeight / 2 {
                    wide.append(box)
                }
                continue
            }
            boxes.append(box)
            guard clippedRow, dx > 2, dx < dy else { continue }
            // The leading run skips both horizontal edges. On the right
            // the outline continues one pixel past the tile, so give it
            // an outer boundary without moving the original divider.
            if x0 == xMargins.leading, x0 == dividers.first, verticalSupport[x0] == dy - 2 {
                cut = box
            } else if x1 == w - xMargins.trailing, x1 == dividers.last, verticalSupport[x1] == dy - 1 {
                if reachesCut(y0, aligned: y0 <= yMargins.leading)
                    || reachesCut(y1 - 1, aligned: y1 >= h - yMargins.trailing) {
                    dividers.append(x1 + 1)
                    cut = box
                }
            }
        }
        if let cut {
            // A short stroke extending past the portrait can close the
            // gap to its reply. A cropped rounded corner stays inside
            // that column even when its visible outline is narrower.
            boxes.removeAll { part in
                guard part.minY == 0 || part.maxY >= CGFloat(h - 1) / scale,
                      part.height < cut.height / 2,
                      part.minX < cut.minX || part.maxX > cut.maxX else { return false }
                let shift = max(abs(part.minX - cut.minX), abs(part.maxX - cut.maxX))
                return shift <= cut.width / 3
            }
        }
        let columns = dividers.map { CGFloat($0) / scale }
        if !wide.isEmpty {
            let layout = ChatLayout(width: CGFloat(image.width), components: boxes, lines: lines,
                                    dividers: columns, times: times)
            boxes += wide.filter { layout.isWideReply($0, among: wide) }
        }
        return (boxes, columns)
    }
}
