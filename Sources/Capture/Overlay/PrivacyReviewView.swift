import AppKit

/// Modal only within the frozen capture. No clipboard writes or exports during review.
@MainActor
final class PrivacyReviewView: NSView {
    private let selection: CGRect
    private let bar = NSStackView()
    private let message = NSTextField(labelWithString: "正在本机识别…")
    private let confirm = NSButton(title: "应用", target: nil, action: nil)
    private var worker: Task<[CGRect], Error>?
    private var regions: [CGRect] = []
    private var excluded = Set<Int>()
    var onFinish: (([CGRect]) -> Void)?

    init(frame: CGRect, selection: CGRect) {
        self.selection = selection
        super.init(frame: frame)
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.97).cgColor
        bar.layer?.cornerRadius = 12
        bar.appearance = NSAppearance(named: .darkAqua)
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        bar.spacing = 8
        message.textColor = .white
        confirm.target = self
        confirm.action = #selector(apply)
        confirm.isEnabled = false
        let move = NSButton(title: "换边", target: self, action: #selector(swapEdge))
        move.toolTip = "将操作栏移到屏幕另一侧"
        bar.addArrangedSubview(message)
        bar.addArrangedSubview(move)
        bar.addArrangedSubview(NSButton(title: "取消", target: self, action: #selector(cancel)))
        bar.addArrangedSubview(confirm)
        addSubview(bar)
        positionBar(top: selection.midY < bounds.midY)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func positionBar(top: Bool) {
        let size = bar.fittingSize
        bar.frame = CGRect(x: bounds.midX - size.width / 2, y: top ? bounds.maxY - size.height - 24 : 24,
                           width: size.width, height: size.height)
    }

    @objc private func swapEdge() { positionBar(top: bar.frame.midY < bounds.midY) }

    func start(image: CGImage?, chat: Bool) {
        guard let image else { show(nil); return }
        let task = Task.detached(priority: .userInitiated) { try PrivacyScan.detect(image, chat: chat) }
        worker = task
        Task { [weak self] in
            let result = try? await task.value
            self?.show(result)
        }
    }

    func show(_ candidates: [CGRect]?) {
        regions = candidates ?? []
        excluded.removeAll()
        message.stringValue = candidates == nil ? "识别失败，请手动打码" : "未找到候选区域，请检查原图"
        refresh()
    }

    private func refresh() {
        let count = regions.count - excluded.count
        if !regions.isEmpty {
            message.stringValue = "已选 \(count)/\(regions.count) 处 · 点击切换，请检查遗漏"
        }
        confirm.isEnabled = count > 0
        positionBar(top: bar.frame.midY > bounds.midY)
        needsDisplay = true
    }

    @objc func apply() {
        guard confirm.isEnabled else { return }
        onFinish?(regions.indices.compactMap { excluded.contains($0) ? nil : regions[$0] })
    }

    @objc func cancel() {
        worker?.cancel()
        onFinish?([])
    }

    override func rightMouseDown(with event: NSEvent) { cancel() }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard selection.contains(point) else { return }
        toggle(at: AnnotationCanvasView.normalized(point, in: selection))
    }

    func toggle(at point: CGPoint) {
        guard let index = regions.lastIndex(where: { $0.contains(point) }) else { return }
        if !excluded.insert(index).inserted { excluded.remove(index) }
        refresh()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: selection)
        context.translateBy(x: selection.minX, y: selection.maxY)
        context.scaleBy(x: 1, y: -1)
        let selected = regions.indices.compactMap { excluded.contains($0) ? nil : regions[$0] }
        AnnotationRenderer.draw([.privacyMask(selected)], in: context, renderSize: selection.size, scale: 1)
        for (index, rect) in regions.enumerated() {
            context.setStrokeColor((excluded.contains(index) ? NSColor.systemOrange : NSColor.systemMint).cgColor)
            context.stroke(rect.applying(CGAffineTransform(scaleX: selection.width, y: selection.height)), width: 1.5)
        }
    }
}
