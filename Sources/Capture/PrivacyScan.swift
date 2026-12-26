import Vision

enum PrivacyScan {
    static func isChatTime(_ text: String) -> Bool {
        text.wholeMatch(of: /(?i)\s*(?:yesterday|today|昨天|今天|上午|下午)?\s*(?:[01]?\d|2[0-3])[:：][0-5]\d(?:[:：][0-5]\d)?\s*(?:am|pm)?\s*/) != nil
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
            if isChatTime(candidate.string) { times.append(r) }
            // Cover the whole line even when OCR cannot locate individual characters reliably.
            if sensitive(candidate.string) { regions.append(r) }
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
        let (components, dividers) = contours(image)
        return ChatLayout(width: CGFloat(image.width), components: components, lines: lines,
                          dividers: dividers, times: times).regions()
    }

    /// Trace local edges so the sidebar, chat pane and wallpaper need not share a background.
    /// A hollow avatar or outline is enough. Keep small components for unreadable nicknames.
    /// Bound the flood fill independently of Retina resolution.
    private static func contours(_ image: CGImage) -> (components: [CGRect], dividers: [CGFloat]) {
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
        }
        var active = [Bool](repeating: false, count: w * h)
        // Only continuous edges distinguish panes. Repeated aligned thumbnails also
        // create a lot of vertical edges, but with gaps between them.
        var runs = [Int](repeating: 0, count: w)
        var verticalSupport = [Int](repeating: 0, count: w)
        for y in 0..<h {
            if Task.isCancelled { return ([], []) }
            for x in 0..<w {
                let i = y * w + x
                let vertical = x > 0 && different(4*i, 4*i-4)
                let horizontal = y > 0 && different(4*i, 4*(i-w))
                active[i] = vertical || horizontal
                // Cropped portraits interrupt the color edge on every row,
                // but the window's opacity boundary is continuous.
                let alphaEdge = x > 0 && abs(Int(bytes[4*i+3]) - Int(bytes[4*i-1])) > 7
                runs[x] = (vertical && !horizontal) || alphaEdge ? runs[x] + 1 : 0
                verticalSupport[x] = max(verticalSupport[x], runs[x])
            }
        }
        let dividers = verticalSupport.indices.filter { verticalSupport[$0] > h / 3 }
        // Detach a clipped avatar from the window frame, preserving interior dividers
        // connected to highlighted rows. In a short crop the avatar itself can span a
        // third of the image. Only split near-full-height edges or a shadow boundary.
        for x in dividers where x < w / 10 || x > 9 * w / 10 {
            let column = stride(from: x, to: active.count, by: w)
            let spansFrame = column.lazy.filter { active[$0] }.count >= h * 9 / 10
            for i in column where spansFrame || abs(Int(bytes[4*i+3]) - Int(bytes[4*i-1])) > 7 {
                active[i] = false
            }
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
            let dx = x1-x0+1, dy = y1-y0+1
            guard dx >= 2, dy >= 3, count >= 8, dx < w * 9 / 10, dy < h * 9 / 10 else { continue }
            boxes.append(CGRect(x: CGFloat(x0) / scale, y: CGFloat(y0) / scale,
                                width: CGFloat(dx) / scale, height: CGFloat(dy) / scale))
        }
        return (boxes, dividers.map { CGFloat($0) / scale })
    }
}
