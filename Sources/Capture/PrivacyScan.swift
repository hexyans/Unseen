import Vision

enum PrivacyScan {
    static func sensitive(_ line: String) -> Bool {
        let compact = line.filter { !$0.isWhitespace && $0 != "-" }
        return compact.contains(/(?i)[\w.+%]+@[\w.]+\.[a-z]{2,}/)
            || compact.contains(/(?:^|[^0-9])(?:1[3-9]\d{9}|\d{13,19}[Xx]?)(?!\d)/)
            || compact.contains(/(?:^|[^0-9])(?:\d{1,3}\.){3}\d{1,3}(?!\d)/)
            || compact.contains(/(?i)(?:微信号|WeChatID|密码|验证码|password|secret|token|apikey|accesskey)[:：=].+/)
            || line.contains(/(?i)(?:bearer\s+|sk-|gh[pousr]_|github_pat_)[a-z0-9._-]{8,}/)
    }

    /// Vision uses bottom-left unit rectangles. Layout heuristics work in top-left pixels.
    static func detect(_ image: CGImage, chat: Bool) throws -> [CGRect] {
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
        var lines: [CGRect] = []
        for observation in text.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let r = pixels(observation.boundingBox)
            lines.append(r)
            // Cover the whole line even when OCR cannot locate individual characters reliably.
            if sensitive(candidate.string) { regions.append(r) }
        }
        if chat { regions += chatRegions(image, lines: lines) }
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

    static func chatRegions(_ image: CGImage, lines: [CGRect]) -> [CGRect] {
        let width = CGFloat(image.width)
        let squares = foregroundSquares(image)
        var result: [CGRect] = []
        for box in squares {
            let side = box.width
            let left = box.midX < width / 2
            let nearby = lines.filter { line in
                let gap = left ? line.minX - box.maxX : box.minX - line.maxX
                return (0...side * 1.5).contains(gap)
                    && (-0.2...1.5).contains((line.midY - box.minY) / side)
            }
            let repeated = squares.contains { other in
                abs(other.midX - box.midX) < side * 0.15 && abs(other.width - side) < side * 0.18
                    && abs(other.midY - box.midY) > side
            }
            guard repeated || !nearby.isEmpty else { continue }
            result.append(box)
            // Group labels sit at the avatar's top. A single-line bubble is vertically centred.
            for line in nearby where line.height < side * 0.48 && line.midY < box.minY + side * 0.34 {
                result.append(line)
            }
        }
        if let first = result.min(by: { $0.minY < $1.minY }) {
            for line in lines where line.maxY < first.minY && line.maxY < first.width * 1.55
                && line.height >= first.width * 0.28 && (abs(line.midX - width / 2) < width * 0.12 || line.minX < first.width * 1.5) {
                result.append(line)
            }
        }
        return result
    }

    /// Find avatar silhouettes on the dominant chat background, including non-face pictures.
    /// Bound the flood fill independently of Retina resolution.
    private static func foregroundSquares(_ image: CGImage) -> [CGRect] {
        let scale = min(1, 1600 / CGFloat(max(image.width, image.height)))
        let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            let data = ctx.data else { return [] }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var counts: [Int: Int] = [:]
        for i in stride(from: 0, to: w * h * 4, by: 28) {
            let rgb = Int(bytes[i]) << 16 | Int(bytes[i+1]) << 8 | Int(bytes[i+2])
            counts[rgb, default: 0] += 1
        }
        guard let bg = counts.max(by: { $0.value < $1.value })?.key else { return [] }
        var active = [Bool](repeating: false, count: w * h)
        for i in active.indices {
            active[i] = abs(Int(bytes[4*i]) - (bg >> 16)) > 12
                || abs(Int(bytes[4*i+1]) - ((bg >> 8) & 255)) > 12
                || abs(Int(bytes[4*i+2]) - (bg & 255)) > 12
        }
        var boxes: [CGRect] = []
        var stack: [Int] = []
        for start in active.indices where active[start] {
            if Task.isCancelled { return [] }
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
                if y > 0 { visit(i-w) }
                if y+1 < h { visit(i+w) }
            }
            let dx = x1-x0+1, dy = y1-y0+1
            guard dx >= max(12, w / 65), dx <= w / 4, abs(dx-dy) <= dx / 6,
                  count > dx * dy / 2 else { continue }
            boxes.append(CGRect(x: CGFloat(x0) / scale, y: CGFloat(y0) / scale,
                                width: CGFloat(dx) / scale, height: CGFloat(dy) / scale))
        }
        return boxes
    }
}
