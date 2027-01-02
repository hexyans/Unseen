import AppKit

/// Draft mosaics live on the regular annotation canvas. This layer handles correction
/// and keeps the capture controls out of the way until the user applies or cancels.
@MainActor
final class PrivacyReviewView: NSView {
    private let selection: CGRect
    private let plate: CaptureToolbarPlate
    private let message = NSTextField(labelWithString: "正在本机识别…")
    private let relocate = CaptureToolbarIconButton(symbol: "arrow.up.arrow.down", label: "将操作栏移到另一侧")
    private let dismiss = CaptureToolbarIconButton(symbol: "xmark", label: "取消  Esc")
    private let confirm = CaptureToolbarIconButton(symbol: "checkmark", label: "应用  ↩")
    private var worker: Task<[CGRect], Error>?
    private var regions: [CGRect] = []
    private var excluded = Set<Int>()
    private var anchor: CGPoint?
    private var dragBox: CGRect? { didSet { needsDisplay = true } }
    private var ready = false
    private var atTop: Bool
    var onPreview: (([CGRect]) -> Void)?
    var onFinish: (([CGRect]) -> Void)?

    init(frame: CGRect, selection: CGRect, offscreen: Bool) {
        self.selection = selection
        atTop = selection.midY < frame.midY
        plate = CaptureToolbarPlate(offscreen: offscreen)
        super.init(frame: frame)
        message.font = .systemFont(ofSize: 12, weight: .medium)
        message.alignment = .center
        message.lineBreakMode = .byTruncatingTail
        confirm.isEnabled = false
        confirm.onTap = { [weak self] in self?.apply() }
        dismiss.onTap = { [weak self] in self?.cancel() }
        relocate.onTap = { [weak self] in
            guard let self else { return }
            atTop.toggle()
            positionBar()
        }
        for view in [plate, message, relocate, dismiss, confirm] as [NSView] { addSubview(view) }
        positionBar()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func positionBar() {
        let width = min(bounds.width, max(310, ceil(message.intrinsicContentSize.width) + 160))
        let y = atTop ? min(bounds.maxY - 58, selection.maxY + 12) : max(16, selection.minY - 54)
        let bar = CGRect(x: min(max(0, selection.midX - width / 2), bounds.width - width).rounded(),
                         y: y.rounded(), width: width, height: 42)
        plate.frame = bar
        plate.rim.dividers = [CGRect(x: width - 75, y: 12, width: 1, height: 18)]
        message.frame = CGRect(x: bar.minX + 15, y: bar.midY - 9, width: max(0, width - 134), height: 18)
        for (button, offset) in [(relocate, 113), (dismiss, 70), (confirm, 37)] {
            button.frame = CGRect(x: bar.maxX - CGFloat(offset), y: bar.minY + 5, width: 32, height: 32)
        }
    }

    func start(image: CGImage?) {
        guard let image else {
            // Recognition failure still allows manual masks. Without a frozen
            // frame even a manual correction could hide the wrong content.
            message.stringValue = "未取得预览画面，请取消后重新截图"
            positionBar()
            return
        }
        let task = Task.detached(priority: .userInitiated) { try PrivacyScan.detect(image) }
        worker = task
        Task { [weak self] in
            do {
                let result = try await task.value
                guard !task.isCancelled else { return }
                self?.show(result)
            } catch is CancellationError {
                return
            } catch {
                guard !task.isCancelled else { return }
                DebugLog.log("privacy-scan: failed: \(error.localizedDescription)")
                self?.show(nil)
            }
        }
    }

    func show(_ candidates: [CGRect]?) {
        ready = true
        regions = candidates ?? []
        excluded.removeAll()
        message.stringValue = candidates == nil ? "识别失败，可拖动打码" : "未识别到内容，可拖动打码"
        refresh()
    }

    private var selected: [CGRect] {
        regions.indices.compactMap { excluded.contains($0) ? nil : regions[$0] }
    }

    private func refresh() {
        let boxes = selected
        if !regions.isEmpty { message.stringValue = "已选 \(boxes.count) 处 · 点击切换，拖动补遮" }
        confirm.isEnabled = !boxes.isEmpty
        positionBar()
        onPreview?(boxes)
        needsDisplay = true
    }

    func apply() {
        guard confirm.isEnabled, anchor == nil else { return }
        onFinish?(selected)
    }

    func cancel() {
        worker?.cancel()
        onFinish?([])
    }

    override func rightMouseDown(with event: NSEvent) { cancel() }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard ready, selection.contains(point), !plate.frame.contains(point) else { return }
        anchor = point
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let p = convert(event.locationInWindow, from: nil)
        dragBox = CGRect(x: min(anchor.x, p.x), y: min(anchor.y, p.y),
                         width: abs(anchor.x - p.x), height: abs(anchor.y - p.y)).intersection(selection)
    }

    override func mouseUp(with event: NSEvent) {
        guard let anchor else { return }
        defer { self.anchor = nil; dragBox = nil }
        if let box = dragBox, box.width >= 3, box.height >= 3 {
            regions.append(CGRect(x: (box.minX - selection.minX) / selection.width,
                                  y: (selection.maxY - box.maxY) / selection.height,
                                  width: box.width / selection.width, height: box.height / selection.height))
            refresh()
        } else {
            toggle(at: AnnotationCanvasView.normalized(anchor, in: selection))
        }
    }

    func toggle(at point: CGPoint) {
        guard let index = regions.lastIndex(where: { $0.contains(point) }) else { return }
        if !excluded.insert(index).inserted { excluded.remove(index) }
        refresh()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setStroke()
        for i in excluded {
            let r = regions[i]
            let box = CGRect(x: selection.minX + r.minX * selection.width, y: selection.maxY - r.maxY * selection.height,
                             width: r.width * selection.width, height: r.height * selection.height)
            let path = NSBezierPath(rect: box)
            path.setLineDash([3, 3], count: 2, phase: 0)
            path.stroke()
        }
        if let dragBox {
            NSColor.controlAccentColor.withAlphaComponent(0.2).setFill()
            dragBox.fill()
            NSBezierPath(rect: dragBox).stroke()
        }
    }
}
