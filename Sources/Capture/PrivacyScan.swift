import Vision

enum PrivacyScan {
    static func chatTimeSuffix(_ text: String) -> Range<String.Index>? {
        let pattern = #/
            (?i)(?:^|\s+|\p{Han}|…|\.{2,})
            (
                (?:[•·]\s*)?
                (?:(?:yesterday|today|昨天|今天|上午|下午)\s*)?
                (?:[01]?\d|2[0-3])[:：][0-5]\d(?:[:：][0-5]\d)?\s*(?:am|pm)?
            )\s*$
            /#
        guard let match = text.firstMatch(of: pattern) else { return nil }
        return match.1.startIndex..<match.1.endIndex
    }

    static func sensitive(_ line: String) -> Bool {
        let compact = line.filter { !$0.isWhitespace && $0 != "-" }
        return compact.contains(/(?i)[\w.+%]+@[\w.]+\.[a-z]{2,}/)
            || compact.contains(/(?:^|[^0-9])(?:1[3-9]\d{9}|\d{13,19}[Xx]?)(?!\d)/)
            || compact.contains(/(?:^|[^0-9])(?:\d{1,3}\.){3}\d{1,3}(?!\d)/)
            || compact.contains(/(?i)(?:微信号|WeChatID|密码|验证码|password|secret|token|apikey|accesskey)[:：=].+/)
            || line.contains(/(?i)(?:bearer\s+|sk-|gh[pousr]_|github_pat_)[a-z0-9._-]{8,}/)
    }

    /// Vision uses bottom-left unit rectangles. Layout heuristics work in top-left pixels.
    static func detect(_ image: CGImage) throws -> [CGRect] {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        func pixels(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * width, y: (1 - r.maxY) * height, width: r.width * width, height: r.height * height)
        }
        let text = VNRecognizeTextRequest()
        text.recognitionLanguages = TextRecognition.recognitionLanguages
        text.usesLanguageCorrection = false
        text.recognitionLevel = .accurate
        let faces = VNDetectFaceRectanglesRequest()
        let codes = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([text, faces, codes])
        try Task.checkCancellation()
        var regions = (codes.results ?? []).map { pixels($0.boundingBox) }
        for face in faces.results ?? [] {
            let r = pixels(face.boundingBox)
            regions.append(r.insetBy(dx: -0.18 * r.width, dy: -0.25 * r.height))
        }
        var lines: [CGRect] = [], times: [CGRect] = []
        for observation in text.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let r = pixels(observation.boundingBox)
            lines.append(r)
            let value = candidate.string
            if let range = chatTimeSuffix(value) {
                if value[..<range.lowerBound].allSatisfy(\.isWhitespace) {
                    times.append(r)
                } else if let word = try? candidate.boundingBox(for: range) {
                    let time = pixels(word.boundingBox)
                    if time.minX > r.minX + r.height * 0.5 { times.append(time) }
                }
            }
            // Cover the whole line even when OCR cannot locate individual characters reliably.
            if sensitive(value) { regions.append(r) }
        }
        regions += chatRegions(image, lines: lines, times: times)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let normalized: [CGRect] = regions.compactMap { r in
            let pad = max(2, min(r.width, r.height) * 0.10)
            let box = r.insetBy(dx: -pad, dy: -pad).intersection(bounds)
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

    static func chatRegions(_ image: CGImage, lines: [CGRect], times: [CGRect] = []) -> [CGRect] {
        let (components, dividers) = contours(image, lines: lines)
        let labels = lines.map { line in
            guard let time = times.first(where: { $0.minX > line.minX && abs($0.maxX - line.maxX) < line.height * 0.3
                && abs($0.midY - line.midY) < line.height * 0.3 }) else { return line }
            return beforeTimestamp(line, time: time, components: components)
        }
        return ChatLayout(width: CGFloat(image.width), components: components, lines: labels,
                          dividers: dividers, times: times).regions()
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

    // A shadow fades across many alpha levels. If a low nonzero level
    // covers a substantial area, it can be a translucent pane itself.
    private static func contentAlpha(_ bytes: UnsafePointer<UInt8>, width: Int, height: Int) -> UInt8 {
        var histogram = [Int](repeating: 0, count: 128)
        var samples = 0
        for y in stride(from: 0, to: height, by: 8) {
            for x in stride(from: 0, to: width, by: 8) {
                let alpha = Int(bytes[(y * width + x) * 4 + 3])
                if alpha > 7 && alpha < histogram.count { histogram[alpha] += 1 }
                samples += 1
            }
        }
        let common = histogram.firstIndex { $0 >= max(4, samples / 16) }
        return UInt8(common ?? histogram.count)
    }

    /// Trace local edges so the sidebar, chat pane and wallpaper need not share a background.
    /// A hollow avatar or outline is enough. Keep small components for unreadable nicknames.
    /// Bound the flood fill independently of Retina resolution.
    private static func contours(_ image: CGImage, lines: [CGRect]) -> (components: [CGRect], dividers: [CGFloat]) {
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
        func different(_ i: Int, _ j: Int) -> Bool {
            abs(Int(bytes[i]) - Int(bytes[j])) > 6
                || abs(Int(bytes[i+1]) - Int(bytes[j+1])) > 6
                || abs(Int(bytes[i+2]) - Int(bytes[j+2])) > 6
                || abs(Int(bytes[i+3]) - Int(bytes[j+3])) > 7
        }
        var active = [Bool](repeating: false, count: w * h)
        // Only continuous edges distinguish panes. Repeated aligned thumbnails also
        // create a lot of vertical edges, but with gaps between them.
        var runs = [Int](repeating: 0, count: w)
        var verticalSupport = [Int](repeating: 0, count: w)
        let alphaFloor = contentAlpha(bytes, width: w, height: h)
        func shadowEdge(_ i: Int, step: Int, offset: Int, length: Int) -> Bool {
            guard offset > 0 else { return false }
            let a = bytes[4*i+3], b = bytes[4*(i-step)+3]
            guard abs(Int(a) - Int(b)) > 7 else { return false }
            if min(a, b) < alphaFloor { return true }
            // A rounded edge can span two samples after downscaling.
            // Check one pixel farther on the more transparent side.
            if a < b { return offset + 1 < length && bytes[4*(i+step)+3] < alphaFloor }
            return offset > 1 && bytes[4*(i-2*step)+3] < alphaFloor
        }
        var firstVisible = h, lastVisible = -1
        for y in 0..<h {
            if Task.isCancelled { return ([], []) }
            for x in 0..<w {
                let i = y * w + x
                let alpha = bytes[4*i+3]
                if lastVisible != y && alpha >= alphaFloor {
                    firstVisible = min(firstVisible, y)
                    lastVisible = y
                }
                let vertical = x > 0 && different(4*i, 4*i-4)
                let horizontal = y > 0 && different(4*i, 4*(i-w))
                // Keep the opacity edge as pane evidence, but don't join
                // cropped portraits to the window's rounded corners or shadow.
                let alphaEdge = vertical && shadowEdge(i, step: 1, offset: x, length: w)
                let alphaRow = horizontal && shadowEdge(i, step: w, offset: y, length: h)
                active[i] = (vertical || horizontal) && !alphaEdge && !alphaRow
                runs[x] = (vertical && !horizontal) || alphaEdge ? runs[x] + 1 : 0
                verticalSupport[x] = max(verticalSupport[x], runs[x])
            }
        }
        // The divider and a selected row can outline the whole contact
        // pane. Measure full height without the transparent window padding.
        let contentHeight = lastVisible < firstVisible ? h : lastVisible - firstVisible + 1
        let dividers = verticalSupport.indices.filter { verticalSupport[$0] > h / 3 }
        // Detach a clipped avatar from the window frame, preserving interior dividers
        // connected to highlighted rows. In a short crop the avatar itself can span a
        // third of the image. Only split near-full-height opaque edges here.
        for x in dividers where x < w / 10 || x > 9 * w / 10 {
            let column = stride(from: x, to: active.count, by: w)
            if column.lazy.filter({ active[$0] }).count >= h * 9 / 10 {
                for i in column { active[i] = false }
            }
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
        var boxes: [CGRect] = []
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
            let dx = x1-x0+1, dy = y1-y0+1
            guard dx >= 2, dy >= 3, count >= 8, dx < w * 9 / 10, dy < contentHeight * 9 / 10 else { continue }
            boxes.append(CGRect(x: CGFloat(x0) / scale, y: CGFloat(y0) / scale,
                                width: CGFloat(dx) / scale, height: CGFloat(dy) / scale))
        }
        return (boxes, dividers.map { CGFloat($0) / scale })
    }
}
