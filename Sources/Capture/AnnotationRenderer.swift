import AppKit
import CoreGraphics
import CoreText

/// Draws annotations in a **top-left origin, y-down** space of `renderSize`.
///
/// Callers set that space up (an overlay view flips around its selection, the
/// flattener flips around the image), which is why the same geometry works at
/// point scale and at pixel scale.
@MainActor
enum AnnotationRenderer {
    /// Effective font size of one text/note annotation, before the Retina
    /// scale. The annotation's own size wins so the style panel can change a
    /// single annotation without touching the renderer default.
    static func fontSize(of annotation: Annotation) -> CGFloat {
        annotation.fontSize ?? textFontSize
    }

    /// Text/note font size in points. The renderer multiplies it by `scale`, so
    /// 20 pt on screen becomes 40 px in a 2× export.
    static let textFontSize: CGFloat = 20

    /// Counter badge diameter in points (26 pt ≈ a comfortable 2-digit badge).
    static let counterDiameter: CGFloat = 26

    /// Digit size before fitting. 15 pt fits two digits in the 26 pt badge; a
    /// longer number is scaled down until it fits.
    nonisolated static let counterFontSize: CGFloat = 15

    /// Sticker glyph size in points.
    nonisolated static let stickerFontSize: CGFloat = 40

    /// Padding between note text and the bubble edge.
    static let notePadding: CGFloat = 7

    /// - Parameters:
    ///   - scale: target pixels per annotation point. `1` for overlay drawing,
    ///     `2` for a 2× Retina export.
    ///   - highlighterBlendMode: multiply the ink into the image when available.
    ///     A transparent overlay without captured pixels falls back to normal.
    ///   - mosaic: pixels for `.mosaic`. Passing `nil` (snapshot unavailable)
    ///     covers the selected pixels with an opaque fill.
    static func draw(
        _ annotations: [Annotation],
        in context: CGContext,
        renderSize: CGSize,
        scale: CGFloat,
        highlighterBlendMode: CGBlendMode = .multiply,
        mosaic: MosaicSource? = nil
    ) {
        guard renderSize.width > 0, renderSize.height > 0 else { return }

        for annotation in annotations where !annotation.isPrivacyMask {
            guard annotation.points.count >= 2, annotation.effectiveAlpha > 0 else { continue }
            // A fine stroke can be a fraction of a pixel at the current scale.
            // Preserve the one-pixel fallback for older zero-width strokes.
            let width = annotation.effectiveLineWidth > 0 ? annotation.effectiveLineWidth * scale : 1
            let points = annotation.points.map {
                CGPoint(x: $0.x * renderSize.width, y: $0.y * renderSize.height)
            }
            let color = (annotation.color.usingColorSpace(.sRGB) ?? annotation.color).cgColor

            context.saveGState()
            defer { context.restoreGState() }
            context.setAlpha(annotation.effectiveAlpha)

            switch annotation.tool {
            case .move:
                break

            case .arrow:
                strokeArrow(from: points[0], to: points[points.count - 1],
                            color: color, width: width, scale: scale, in: context)

            case .line:
                context.beginPath()
                context.move(to: points[0])
                context.addLine(to: points[points.count - 1])
                context.setStrokeColor(color)
                context.setLineWidth(width)
                context.setLineCap(.round)
                context.strokePath()

            case .rectangle, .ellipse:
                let box = rect(from: points[0], to: points[points.count - 1])
                let radius = min(6 * scale, width)
                let path = annotation.tool == .ellipse
                    ? CGPath(ellipseIn: box, transform: nil)
                    : CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
                let group = annotation.isFilled && annotation.effectiveAlpha < 1
                if group {
                    context.beginTransparencyLayer(in: box.insetBy(dx: -width, dy: -width), auxiliaryInfo: nil)
                }
                context.addPath(path)
                context.setFillColor(color)
                context.setStrokeColor(color)
                context.setLineWidth(width)
                context.drawPath(using: annotation.isFilled ? .fillStroke : .stroke)
                if group { context.endTransparencyLayer() }

            case .pencil:
                strokePolyline(points, color: color, width: width, in: context)

            case .highlighter:
                context.setBlendMode(highlighterBlendMode)
                strokePolyline(points, color: color, width: width, in: context)

            case .mosaic:
                drawMosaic(annotation, points: points, source: mosaic, scale: scale, in: context)

            case .text, .note:
                drawText(
                    annotation,
                    anchor: points[0],
                    renderSize: renderSize,
                    scale: scale,
                    in: context
                )

            case .counter:
                drawCounter(
                    annotation,
                    anchor: points[0],
                    renderSize: renderSize,
                    scale: scale,
                    in: context
                )

            case .sticker:
                drawSticker(
                    annotation,
                    anchor: points[0],
                    renderSize: renderSize,
                    scale: scale,
                    in: context
                )
            }
        }

        // Paint last so a later manual mosaic sampling the original cannot reveal masked pixels.
        for mask in annotations where mask.isPrivacyMask {
            for i in stride(from: 1, to: mask.points.count, by: 2) {
                let box = rect(from: mask.points[i-1], to: mask.points[i])
                let area = box.applying(CGAffineTransform(scaleX: renderSize.width, y: renderSize.height))
                drawPrivacyTiles(area, scale: scale, in: context)
            }
        }
    }

    private static func drawPrivacyTiles(_ area: CGRect, scale: CGFloat, in context: CGContext) {
        let box = area.integral
        context.saveGState()
        defer { context.restoreGState() }
        context.setShouldAntialias(false)
        context.clip(to: box)
        let side = max(4, (6 * scale).rounded())
        for row in 0..<Int(ceil(box.height / side)) {
            for col in 0..<Int(ceil(box.width / side)) {
                let shade = (row * 7 + col * 3 + row * col) % 5
                context.setFillColor(gray: 0.21 + CGFloat(shade) * 0.055, alpha: 1)
                context.fill(CGRect(x: box.minX + CGFloat(col) * side, y: box.minY + CGFloat(row) * side,
                                    width: side, height: side))
            }
        }
    }

    /// Rasterise `base` plus annotations at the base image's pixel resolution.
    ///
    /// `referencePointSize` is the selection's logical size (points). The
    /// scale factor is derived from the **pixel** width divided by it, so a
    /// Retina shot's annotation lands at the right pixel and keeps the stroke
    /// width the user saw on screen.
    static func flattened(
        base: CGImage,
        annotations: [Annotation],
        referencePointSize: CGSize,
        viewportHeight: Int? = nil
    ) -> CGImage? {
        let width = base.width
        let height = base.height
        guard width > 0, height > 0 else { return nil }
        guard !annotations.isEmpty else { return base }

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            // Keep the capture's own RGB space (many Macs capture in Display
            // P3). Forcing DeviceRGB would shift every colour in the image, not
            // just the annotation. Non-RGB sources fall back to sRGB.
            space: (base.colorSpace?.model == .rgb
                ? base.colorSpace! : CGColorSpaceCreateDeviceRGB()),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let pixelSize = CGSize(width: width, height: height)
        context.interpolationQuality = .high
        // The bitmap context is bottom-left origin, which is how CGImage wants
        // to be drawn so it comes out upright.
        context.draw(base, in: CGRect(origin: .zero, size: pixelSize))

        // Scroll annotations are measured in viewport heights from the document top.
        let viewportRatio = CGFloat(min(height, max(1, viewportHeight ?? height))) / CGFloat(height)
        let documentAnnotations = viewportRatio == 1 ? annotations : annotations.map { $0.mappingY(scale: viewportRatio) }
        var mosaic: MosaicSource?
        let referenceWidth = referencePointSize.width > 0
            ? referencePointSize.width
            : pixelSize.width
        let scale = CGFloat(width) / referenceWidth

        if annotations.contains(where: { $0.tool == .mosaic }) {
            mosaic = MosaicSource.flattening(image: base, scale: scale)
        }

        // Annotation geometry is top-left y-down, so it gets its own flip.
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(documentAnnotations, in: context, renderSize: pixelSize, scale: scale, mosaic: mosaic)
        context.restoreGState()

        return context.makeImage()
    }

    // MARK: - Mosaic

    private static func drawMosaic(
        _ annotation: Annotation,
        points: [CGPoint],
        source: MosaicSource?,
        scale: CGFloat,
        in context: CGContext
    ) {
        let destination = rect(from: points[0], to: points[points.count - 1])
        guard !destination.isEmpty else { return }

        if let source,
           let pixelRect = source.pixelRect(annotation.boundingRectNormalized),
           let crop = source.image.cropping(to: pixelRect),
           let pixelated = Pixelator.pixelate(crop, blockSize: source.blockSizePixels(for: annotation.mosaicBlockSize)) {
            context.saveGState()
            context.interpolationQuality = .none
            context.clip(to: destination)
            // CGImage rows start at the top; the annotation context already
            // runs downward. Flip the raster locally, keeping its crop in place.
            context.translateBy(x: destination.minX, y: destination.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(pixelated, in: CGRect(origin: .zero, size: destination.size))
            context.restoreGState()
            return
        }

        // A missing snapshot or a failed crop must still cover the selected pixels.
        context.saveGState()
        let group = annotation.effectiveAlpha < 1
        if group {
            context.beginTransparencyLayer(in: destination.insetBy(dx: -scale, dy: -scale), auxiliaryInfo: nil)
        }
        context.setFillColor(NSColor(white: 0.35, alpha: 1).cgColor)
        context.fill(destination)
        context.setStrokeColor(
            NSColor.black.withAlphaComponent(0.55).cgColor
        )
        context.setLineWidth(max(1, 1.5 * scale))
        context.setLineDash(phase: 0, lengths: [4 * scale, 3 * scale])
        context.stroke(destination.insetBy(dx: 0.5 * scale, dy: 0.5 * scale))
        context.setLineDash(phase: 0, lengths: [])
        if group { context.endTransparencyLayer() }
        context.restoreGState()
    }

    // MARK: - Text metrics

    /// One laid-out line: the CTLine plus the numbers every placement and every
    /// assertion needs. Shared by the renderer and the self test so "where the
    /// text lands" has exactly one definition.
    struct TextRun {
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
        let leading: CGFloat

        var lineHeight: CGFloat { ascent + descent + leading }
        /// Line-box rect with its top-left at `origin` (y-down space).
        func rect(at origin: CGPoint) -> CGRect {
            CGRect(
                origin: origin,
                size: CGSize(width: width, height: ascent + descent)
            )
        }
    }

    /// Build the line for one payload. `color == nil` leaves the colour
    /// unset — that is what makes emoji keep their colour glyphs (a foreground
    /// colour would only tint fallback text). `monospacedDigits` is for the
    /// counter, whose "1" and "8" must have the same width.
    static func textRun(
        _ string: String,
        fontSize: CGFloat,
        weight: NSFont.Weight,
        color: NSColor?,
        monospacedDigits: Bool = false
    ) -> TextRun? {
        guard !string.isEmpty, fontSize > 0 else { return nil }
        let font = monospacedDigits
            ? NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: weight)
            : NSFont.systemFont(ofSize: fontSize, weight: weight)
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if let color {
            attributes[.foregroundColor] = color
        }
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: string, attributes: attributes)
        )
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        )
        return TextRun(
            line: line,
            width: width,
            ascent: ascent,
            descent: descent,
            leading: leading
        )
    }

    // MARK: - Geometry (shared by the renderer and the self test)

    /// Normalised anchor → the caller's y-down render space.
    static func anchorPoint(_ annotation: Annotation, renderSize: CGSize) -> CGPoint? {
        guard let point = annotation.points.first,
              point.x.isFinite, point.y.isFinite else { return nil }
        return CGPoint(x: point.x * renderSize.width, y: point.y * renderSize.height)
    }

    /// Badge circle of a `.counter`, kept fully inside the selection so a badge
    /// dropped on the border is nudged inward instead of clipped in half.
    static func counterRect(
        anchor: CGPoint,
        renderSize: CGSize,
        scale: CGFloat = 1,
        fontSize: CGFloat = counterFontSize
    ) -> CGRect {
        let diameter = counterDiameter * (fontSize / counterFontSize) * scale
        let maxX = max(0, renderSize.width - diameter)
        let maxY = max(0, renderSize.height - diameter)
        return CGRect(
            x: min(max(anchor.x - diameter / 2, 0), maxX),
            y: min(max(anchor.y - diameter / 2, 0), maxY),
            width: diameter,
            height: diameter
        )
    }

    /// Sticky-note bubble in the caller's y-down space. It is *pushed back*
    /// inside `renderSize` when the click is near the right / bottom edge, and
    /// only shrunk when it still would not fit — so the capture edge can never
    /// cut it.
    static func noteBubbleRect(
        _ annotation: Annotation,
        renderSize: CGSize,
        scale: CGFloat = 1
    ) -> CGRect? {
        guard annotation.tool == .note,
              let text = annotation.text,
              let run = textRun(
                  text,
                  fontSize: fontSize(of: annotation) * scale,
                  weight: .semibold,
                  color: nil
              ),
              let anchor = anchorPoint(annotation, renderSize: renderSize)
        else { return nil }
        return notePlacement(
            run: run,
            anchor: anchor,
            renderSize: renderSize,
            scale: scale
        ).bubble
    }

    /// Line-box rect of `.text` / `.note` (top-left origin, y-down). For a note
    /// this is the text inside the bubble, padding included.
    static func textLineRect(
        _ annotation: Annotation,
        renderSize: CGSize,
        scale: CGFloat = 1
    ) -> CGRect? {
        guard annotation.tool.isTextTool,
              let text = annotation.text,
              let run = textRun(
                  text,
                  fontSize: fontSize(of: annotation) * scale,
                  weight: .semibold,
                  color: nil
              ),
              let anchor = anchorPoint(annotation, renderSize: renderSize)
        else { return nil }
        let placement = textPlacement(
            annotation,
            run: run,
            anchor: anchor,
            renderSize: renderSize,
            scale: scale
        )
        return run.rect(at: placement.textOrigin)
    }

    /// Glyph-box rect of a `.sticker` (top-left origin, y-down).
    static func stickerRect(
        _ annotation: Annotation,
        renderSize: CGSize,
        scale: CGFloat = 1
    ) -> CGRect? {
        guard annotation.tool == .sticker,
              let text = annotation.text,
              let run = textRun(
                  text,
                  fontSize: (annotation.fontSize ?? stickerFontSize) * scale,
                  weight: .regular,
                  color: nil
              ),
              let anchor = anchorPoint(annotation, renderSize: renderSize)
        else { return nil }
        return stickerPlacement(
            run: run,
            anchor: anchor,
            renderSize: renderSize
        ).rect
    }

    // MARK: - Text / note / counter / sticker

    private struct TextPlacement {
        /// Bubble (`.note`) or line box (`.text`).
        let bubble: CGRect
        /// Area the glyphs may occupy; `.note` clips to it.
        let content: CGRect
        let textOrigin: CGPoint
    }

    private static func textPlacement(
        _ annotation: Annotation,
        run: TextRun,
        anchor: CGPoint,
        renderSize: CGSize,
        scale: CGFloat
    ) -> TextPlacement {
        if annotation.tool == .note {
            return notePlacement(
                run: run,
                anchor: anchor,
                renderSize: renderSize,
                scale: scale
            )
        }
        // Plain text starts exactly at its anchor: the inline field is placed
        // by the overlay and the committed text must land where the box was.
        let line = run.rect(at: anchor)
        return TextPlacement(bubble: line, content: line, textOrigin: anchor)
    }

    private static func notePlacement(
        run: TextRun,
        anchor: CGPoint,
        renderSize: CGSize,
        scale: CGFloat
    ) -> TextPlacement {
        let padding = notePadding * scale
        let natural = CGSize(
            width: run.width + padding * 2,
            height: run.ascent + run.descent + padding * 2
        )
        let size = CGSize(
            width: min(natural.width, max(renderSize.width, 1)),
            height: min(natural.height, max(renderSize.height, 1))
        )
        // Clamping the origin is what pushes the bubble back inside; shrinking
        // (above) is the last resort for a bubble wider than the selection.
        let origin = CGPoint(
            x: min(max(anchor.x, 0), max(0, renderSize.width - size.width)),
            y: min(max(anchor.y, 0), max(0, renderSize.height - size.height))
        )
        let bubble = CGRect(origin: origin, size: size)
        let content = bubble.insetBy(dx: padding, dy: padding)
        return TextPlacement(
            bubble: bubble,
            content: content,
            textOrigin: content.origin
        )
    }

    private static func stickerPlacement(
        run: TextRun,
        anchor: CGPoint,
        renderSize: CGSize
    ) -> (rect: CGRect, baseline: CGPoint) {
        let height = run.ascent + run.descent
        var origin = CGPoint(x: anchor.x - run.width / 2, y: anchor.y - height / 2)
        origin.x = min(max(origin.x, 0), max(0, renderSize.width - run.width))
        origin.y = min(max(origin.y, 0), max(0, renderSize.height - height))
        let rect = CGRect(
            origin: origin,
            size: CGSize(width: run.width, height: height)
        )
        return (rect, CGPoint(x: rect.minX, y: rect.minY + run.ascent))
    }

    private static func drawText(
        _ annotation: Annotation,
        anchor: CGPoint,
        renderSize: CGSize,
        scale: CGFloat,
        in context: CGContext
    ) {
        guard let text = annotation.text,
              let run = textRun(
                  text,
                  fontSize: fontSize(of: annotation) * scale,
                  weight: .semibold,
                  color: annotation.color.usingColorSpace(.sRGB) ?? annotation.color
              )
        else { return }

        let placement = textPlacement(
            annotation,
            run: run,
            anchor: anchor,
            renderSize: renderSize,
            scale: scale
        )
        let baseline = CGPoint(
            x: placement.textOrigin.x,
            y: placement.textOrigin.y + run.ascent
        )

        if annotation.tool == .note {
            let group = annotation.effectiveAlpha < 1
            if group {
                context.beginTransparencyLayer(in: placement.bubble.insetBy(dx: -1, dy: -1), auxiliaryInfo: nil)
            }
            drawNoteBubble(placement.bubble, scale: scale, in: context)
            // A bubble narrowed by the selection edge clips its text instead of
            // leaking glyphs outside itself.
            context.saveGState()
            context.clip(to: placement.content)
            drawLine(run, baseline: baseline, in: context)
            context.restoreGState()
            if group { context.endTransparencyLayer() }
        } else {
            drawLine(run, baseline: baseline, in: context)
        }
    }

    /// Pale yellow sticky note with a thin warm border.
    private static func drawNoteBubble(
        _ bubble: CGRect,
        scale: CGFloat,
        in context: CGContext
    ) {
        let radius = min(6 * scale, bubble.height / 2, bubble.width / 2)
        let fill = NSColor(
            srgbRed: 1.00,
            green: 0.96,
            blue: 0.72,
            alpha: 0.97
        ).cgColor
        let border = NSColor(
            srgbRed: 0.52,
            green: 0.42,
            blue: 0.14,
            alpha: 0.90
        ).cgColor

        context.saveGState()
        context.addPath(CGPath(
            roundedRect: bubble,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        ))
        context.setFillColor(fill)
        context.fillPath()
        context.addPath(CGPath(
            roundedRect: bubble.insetBy(dx: 0.5 * scale, dy: 0.5 * scale),
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        ))
        context.setStrokeColor(border)
        context.setLineWidth(max(1, scale))
        context.strokePath()
        context.restoreGState()
    }

    /// Solid badge with white, bold, monospaced digits centred in it.
    private static func drawCounter(
        _ annotation: Annotation,
        anchor: CGPoint,
        renderSize: CGSize,
        scale: CGFloat,
        in context: CGContext
    ) {
        guard let text = annotation.text, !text.isEmpty else { return }
        let pointSize = annotation.fontSize ?? counterFontSize
        let badge = counterRect(anchor: anchor, renderSize: renderSize, scale: scale, fontSize: pointSize)
        let group = annotation.effectiveAlpha < 1
        if group {
            context.beginTransparencyLayer(in: badge.insetBy(dx: -1, dy: -1), auxiliaryInfo: nil)
        }
        defer { if group { context.endTransparencyLayer() } }

        context.saveGState()
        context.setFillColor(
            (annotation.color.usingColorSpace(.sRGB) ?? annotation.color).cgColor
        )
        context.fillEllipse(in: badge)
        context.restoreGState()

        // Shrink the digits until they fit; 3+ digit sequences get smaller.
        let available = badge.width * 0.78
        var fontSize = pointSize * scale
        var run = textRun(
            text,
            fontSize: fontSize,
            weight: .bold,
            color: .white,
            monospacedDigits: true
        )
        if let current = run, current.width > available, current.width > 0 {
            fontSize *= available / current.width
            run = textRun(
                text,
                fontSize: fontSize,
                weight: .bold,
                color: .white,
                monospacedDigits: true
            )
        }
        guard let run else { return }

        // Vertically centre the glyph box on the badge centre (y-down space:
        // the baseline sits (ascent − descent) / 2 below the centre).
        let baseline = CGPoint(
            x: badge.midX - run.width / 2,
            y: badge.midY + (run.ascent - run.descent) / 2
        )
        drawLine(run, baseline: baseline, in: context)
    }

    /// `.sticker`: one emoji glyph, centred on the click. No foreground colour
    /// is set — Apple Color Emoji ignores it and the glyphs stay in colour.
    private static func drawSticker(
        _ annotation: Annotation,
        anchor: CGPoint,
        renderSize: CGSize,
        scale: CGFloat,
        in context: CGContext
    ) {
        guard let text = annotation.text,
              let run = textRun(
                  text,
                  fontSize: (annotation.fontSize ?? stickerFontSize) * scale,
                  weight: .regular,
                  color: nil
              )
        else { return }
        let placement = stickerPlacement(
            run: run,
            anchor: anchor,
            renderSize: renderSize
        )
        drawLine(run, baseline: placement.baseline, in: context)
    }

    /// Draw one CTLine upright inside the caller's y-down space, baseline at
    /// `baseline`. CoreText draws in an unflipped space, hence the local flip.
    private static func drawLine(
        _ run: TextRun,
        baseline: CGPoint,
        in context: CGContext
    ) {
        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: baseline.x, y: baseline.y)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(run.line, context)
        context.restoreGState()
    }

    // MARK: - Primitives

    private static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }

    private static func strokePolyline(
        _ points: [CGPoint],
        color: CGColor,
        width: CGFloat,
        in context: CGContext
    ) {
        context.beginPath()
        context.move(to: points[0])
        for point in points.dropFirst() { context.addLine(to: point) }
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
    }

    private static func strokeArrow(
        from start: CGPoint,
        to end: CGPoint,
        color: CGColor,
        width: CGFloat,
        scale: CGFloat,
        in context: CGContext
    ) {
        context.beginPath()
        context.move(to: start)
        context.addLine(to: end)
        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength = max(10 * scale, width * 4)
        let spread = CGFloat.pi / 7

        context.move(to: end)
        context.addLine(to: CGPoint(
            x: end.x - headLength * cos(angle - spread),
            y: end.y - headLength * sin(angle - spread)
        ))
        context.move(to: end)
        context.addLine(to: CGPoint(
            x: end.x - headLength * cos(angle + spread),
            y: end.y - headLength * sin(angle + spread)
        ))
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
    }
}

extension CapturedScreenshot {
    /// Bake annotations into the pixels. Returns `self` unchanged when there is
    /// nothing to draw, which is what keeps unannotated captures byte-identical
    /// to P0.
    @MainActor
    func flattened(annotations: [Annotation]) -> CapturedScreenshot? {
        guard !annotations.isEmpty else { return self }
        guard let flattened = AnnotationRenderer.flattened(
            base: image,
            annotations: annotations,
            referencePointSize: pointSize
        ) else { return nil }
        return CapturedScreenshot(image: flattened, scale: scale, contour: contour)
    }
}
