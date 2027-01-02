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
        let (components, dividers) = PrivacyScanContours.extract(image, lines: lines, times: times)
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
}
