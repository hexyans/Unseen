import AppKit
import CoreGraphics

/// The annotation tools the overlay exposes. `move` is the selection transform
/// tool and deliberately lives in the same enum as the drawing tools so the
/// toolbar can render one mutually exclusive row.
///
/// Three interaction families:
///
/// * **drag** — arrow / rectangle / ellipse / line / pencil / highlighter /
///   mosaic paint a stroke between mouse-down and mouse-up;
/// * **inline field** — text / note wait for a click, open an `NSTextField` and
///   commit what was typed;
/// * **click placement** — counter stamps the next number immediately, sticker
///   opens the emoji picker and then stamps the chosen glyph.
///
/// P1b-1 added mosaic / text / note; P1b-2 adds counter and sticker, which is
/// why the tool row is now twelve buttons wide.
enum AnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case move
    case arrow
    case rectangle
    case ellipse
    case line
    case pencil
    case highlighter
    case mosaic
    case text
    case note
    case counter
    case sticker

    var id: String { rawValue }

    var title: String {
        switch self {
        case .move: "移动"
        case .arrow: "箭头"
        case .rectangle: "矩形"
        case .ellipse: "椭圆"
        case .line: "直线"
        case .pencil: "铅笔"
        case .highlighter: "高亮"
        case .mosaic: "马赛克"
        case .text: "文本"
        case .note: "步骤标注"
        case .counter: "序号"
        case .sticker: "贴纸"
        }
    }

    /// SF Symbol names. `hand.raised` for move is the same metaphor iShot uses
    /// for its pan tool; the rest are visually distinct at 13 pt.
    var symbol: String {
        switch self {
        case .move: "hand.raised"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .pencil: "scribble"
        case .highlighter: "highlighter"
        case .mosaic: "squareshape.split.2x2"
        case .text: "text.cursor"
        case .note: "note.text"
        case .counter: "number.circle"
        // `face.smiling` is a multi-layer symbol: the toolbar's single-colour
        // palette collapses it into a solid blob at 13 pt. The masks stay
        // legible as an outline and read as "sticker".
        case .sticker: "theatermasks"
        }
    }

    /// `true` for every tool that paints between mouse-down and mouse-up.
    /// `move` pans the selection; the click tools place one point instead.
    var isDrawingTool: Bool {
        self != .move && !isClickPlacement
    }

    /// Text and note share the inline input flow and differ only in rendering.
    var isTextTool: Bool { self == .text || self == .note }

    /// Tools that place a single anchor on click rather than dragging a stroke.
    /// Text/note then open an inline field, counter stamps immediately, sticker
    /// asks for an emoji first.
    var isClickPlacement: Bool { isTextTool || self == .counter || self == .sticker }

    /// Tools whose annotation is meaningless without a non-empty string.
    /// Counter and sticker build their own payload, so they are excluded.
    var requiresText: Bool { isTextTool }

    /// Freehand tools keep the whole sampled polyline; the other drawing tools
    /// only use the first and last point.
    var isFreehand: Bool { self == .pencil || self == .highlighter }

    /// Highlighter is rendered four times wider than the pencil (see
    /// `Annotation.effectiveLineWidth`), so its stored pen size matches the
    /// pencil and the marker ends up ~4× the pen stroke.
    var defaultLineWidth: CGFloat {
        switch self {
        case .move, .mosaic, .text, .note, .counter, .sticker: 0
        case .arrow, .line: 3
        case .rectangle, .ellipse: 2.5
        case .pencil: 2.5
        case .highlighter: 2.5
        }
    }

    /// Fixed sRGB colours rather than `systemRed`/`systemYellow`: the same value
    /// has to rasterise identically in the overlay (dark appearance) and in the
    /// exported bitmap (no appearance), and the self test checks the pixels.
    var defaultColor: NSColor {
        switch self {
        case .move: .white
        case .arrow: NSColor(srgbRed: 0.93, green: 0.20, blue: 0.22, alpha: 1)
        case .rectangle: NSColor(srgbRed: 0.13, green: 0.70, blue: 0.38, alpha: 1)
        case .ellipse: NSColor(srgbRed: 0.16, green: 0.47, blue: 0.96, alpha: 1)
        case .line: NSColor(srgbRed: 0.98, green: 0.62, blue: 0.10, alpha: 1)
        case .pencil: NSColor(srgbRed: 0.85, green: 0.20, blue: 0.75, alpha: 1)
        case .highlighter: NSColor(srgbRed: 1.00, green: 0.90, blue: 0.15, alpha: 1)
        case .mosaic: NSColor(srgbRed: 0.70, green: 0.70, blue: 0.70, alpha: 1)
        case .text: NSColor(srgbRed: 0.92, green: 0.14, blue: 0.16, alpha: 1)
        case .note: NSColor(srgbRed: 0.24, green: 0.19, blue: 0.06, alpha: 1)
        // Solid red badge with white digits, like iShot's counter tool.
        case .counter: NSColor(srgbRed: 0.93, green: 0.20, blue: 0.22, alpha: 1)
        // Never used as a tint: emoji are colour glyphs and ignore it.
        case .sticker: .white
        }
    }
}

/// One annotation, stored as a value type so the undo stack is just an array.
///
/// Geometry is **normalised to the selection** (0…1, top-left origin). That is
/// what makes an annotation follow the selection while a handle is dragged:
/// the normalised point does not change and the canvas simply multiplies by the
/// new selection size. It also makes the same value render correctly at overlay
/// point scale and at Retina pixel scale.
struct Annotation: Equatable {
    var tool: AnnotationTool

    /// Top-left coordinates in viewport units. A long document may span multiple viewport heights.
    /// - arrow / rectangle / ellipse / line: `[start, end]`
    /// - pencil / highlighter: the full sampled polyline
    var points: [CGPoint]

    var color: NSColor
    var opacity: CGFloat
    var isFilled: Bool
    var mosaicBlockSize: CGFloat
    /// A single undoable set of mosaic regions, stored as pairs of opposite corners.
    var isPrivacyMask = false

    static func privacyMask(_ regions: [CGRect], blockSize: CGFloat = MosaicSource.blockPoints) -> Annotation {
        let corners = regions.flatMap { [CGPoint(x: $0.minX, y: $0.minY), CGPoint(x: $0.maxX, y: $0.maxY)] }
        var mask = Annotation(tool: .mosaic, points: corners, color: .black, lineWidth: 0)
        mask.mosaicBlockSize = blockSize
        mask.isPrivacyMask = true
        return mask
    }

    /// Stroke width in *points*. The renderer scales it when the target is a
    /// pixel buffer (Retina), so 3 pt stays 3 pt on screen and becomes 6 px at
    /// 2×.
    var lineWidth: CGFloat

    /// Text/note font size in points. `nil` keeps the renderer default, so old
    /// annotations and every non-text tool stay unchanged.
    var fontSize: CGFloat?

    /// Payload for `.text` / `.note` / `.counter` / `.sticker`. `nil` for every
    /// other tool; the store rejects a text annotation whose payload is empty.
    ///
    /// * `.text` / `.note` — the typed string
    /// * `.counter` — the decimal number (`"1"`, `"2"`, …)
    /// * `.sticker` — the emoji scalar sequence
    ///
    /// Reusing one string field keeps `Annotation` trivially `Equatable` and
    /// makes the undo stack a plain array; the tool discriminates the meaning.
    var text: String?

    init(
        tool: AnnotationTool,
        points: [CGPoint],
        color: NSColor,
        lineWidth: CGFloat,
        fontSize: CGFloat? = nil,
        text: String? = nil,
        opacity: CGFloat? = nil,
        isFilled: Bool = false,
        mosaicBlockSize: CGFloat = MosaicSource.blockPoints
    ) {
        self.tool = tool
        self.points = points
        // Older callers pass the marker's opacity in its colour. Store the ink
        // and the annotation-wide opacity separately so compositing applies it once.
        self.color = color.alphaComponent == 1 ? color : color.withAlphaComponent(1)
        self.opacity = opacity ?? color.alphaComponent
        self.isFilled = tool.supportsFill && isFilled
        self.mosaicBlockSize = mosaicBlockSize
        self.lineWidth = lineWidth
        self.fontSize = fontSize
        self.text = text
    }

    init(tool: AnnotationTool, points: [CGPoint], style: AnnotationStyle, text: String? = nil) {
        self.init(
            tool: tool, points: points, color: style.color,
            lineWidth: tool.isDrawingTool ? style.lineWidth : 0,
            fontSize: tool.supportsFontSize ? style.fontSize : nil, text: text,
            opacity: style.opacity, isFilled: style.isFilled,
            mosaicBlockSize: tool == .mosaic ? style.lineWidth : MosaicSource.blockPoints
        )
    }

    /// Convert viewport-relative Y coordinates to another origin or image height.
    func mappingY(scale: CGFloat = 1, offset: CGFloat = 0) -> Self {
        guard scale != 1 || offset != 0 else { return self }
        var copy = self
        copy.points = points.map { CGPoint(x: $0.x, y: $0.y * scale + offset) }
        return copy
    }

    var requiresText: Bool { tool.requiresText }

    var hasText: Bool {
        !(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Numeric payload of a `.counter` annotation, parsed from `text`.
    /// `nil` for every other tool (and for a malformed counter payload).
    var counterValue: Int? {
        guard tool == .counter, let text else { return nil }
        return Int(text)
    }

    /// Freehand tools use every point; the rest use the first and the last.
    var isFreehand: Bool { tool.isFreehand }

    /// The highlighter nib stays four times wider at every stroke setting.
    var effectiveLineWidth: CGFloat {
        tool == .highlighter ? lineWidth * 4 : lineWidth
    }

    var effectiveAlpha: CGFloat {
        min(1, max(0, opacity))
    }

    var boundingRectNormalized: CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Reject a click that produced no visible stroke. Lengths are compared in
    /// the selection's *points* because the normalised space is anisotropic.
    func hasMinimumGeometry(in selectionSize: CGSize) -> Bool {
        let scaled = points.lazy
            .filter { $0.x.isFinite && $0.y.isFinite }
            .map { CGPoint(x: $0.x * selectionSize.width, y: $0.y * selectionSize.height) }
        guard let first = scaled.first else { return false }
        // A mosaic needs a nonempty destination rectangle, even on a long drag.
        if tool == .mosaic, !isPrivacyMask {
            guard let last = scaled.last, first.x != last.x, first.y != last.y else { return false }
        }
        var previous = first
        var length: CGFloat = 0
        for point in scaled.dropFirst() {
            length += hypot(point.x - previous.x, point.y - previous.y)
            if length >= 2.5 { return true }
            previous = point
        }
        return false
    }
}

// MARK: - Undo / redo

/// The annotation array plus its undo/redo history.
///
/// Undo pops the newest annotation into the redo stack; adding a new annotation
/// clears redo (the usual non-linear-history rule). No annotation mutation
/// exists in P1a, so snapshotting whole arrays would only duplicate storage.
///
/// **Counter high-water mark.** The next badge number is
/// `max(highest live counter, highest counter ever added) + 1`. The second
/// term is the important one: after undoing the "2" badge the live maximum is
/// 1, but the next badge must be 3, not 2 — otherwise a user who undoes a
/// misplaced badge ends up with two "2"s in one screenshot. Redo restores the
/// popped annotation without lowering the mark, so the numbering never
/// reuses a value within a session.
@MainActor
final class AnnotationStore {
    private(set) var annotations: [Annotation] = []
    private(set) var redoStack: [Annotation] = []

    /// Highest counter value this session has ever produced. Undo and redo do
    /// not touch it; `removeAll` (a fresh selection) resets it.
    private(set) var counterHighWater = 0

    /// Fired after every successful mutation so the canvas and the toolbar can
    /// refresh without the callers duplicating the wiring.
    var onChange: (() -> Void)?

    var canUndo: Bool { !annotations.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Number the next counter badge will carry.
    var nextCounterValue: Int {
        let live = annotations.compactMap(\.counterValue).max() ?? 0
        return max(counterHighWater, live) + 1
    }

    @discardableResult
    func add(_ annotation: Annotation) -> Bool {
        guard annotation.points.count >= 2 else { return false }
        if annotation.requiresText, !annotation.hasText { return false }
        annotations.append(annotation)
        if let value = annotation.counterValue {
            counterHighWater = max(counterHighWater, value)
        }
        redoStack.removeAll()
        onChange?()
        return true
    }

    @discardableResult
    func undo() -> Bool {
        guard let last = annotations.popLast() else { return false }
        redoStack.append(last)
        onChange?()
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let restored = redoStack.popLast() else { return false }
        annotations.append(restored)
        onChange?()
        return true
    }

    /// Privacy regions are valid only for the frozen frame they were drawn on.
    func discardUndonePrivacyMasks() {
        guard redoStack.contains(where: \.isPrivacyMask) else { return }
        redoStack.removeAll(where: \.isPrivacyMask)
        onChange?()
    }

    func removeAll() {
        guard !annotations.isEmpty || !redoStack.isEmpty else {
            counterHighWater = 0
            return
        }
        annotations.removeAll()
        redoStack.removeAll()
        counterHighWater = 0
        onChange?()
    }
}
