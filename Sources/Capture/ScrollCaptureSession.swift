import AppKit

/// Stop keeps the composed image editable. A terminal action requested during
/// composition is applied once, when that image becomes available.
enum ScrollConfirmation {
    case collecting(CaptureDelivery?)
    case editing(CapturedScreenshot)
    case discarded

    enum Decision: Equatable {
        case stop, wait, review, ignore
        case deliver(CaptureDelivery)
    }

    mutating func request(_ delivery: CaptureDelivery?) -> Decision {
        guard let delivery else { return .ignore }
        switch self {
        case .collecting(let previous):
            self = .collecting(delivery)
            return previous == nil ? .stop : .wait
        case .editing: return .deliver(delivery)
        case .discarded: return .ignore
        }
    }

    mutating func completed(_ shot: CapturedScreenshot) -> Decision {
        guard case .collecting(let pending) = self else { return .ignore }
        self = .editing(shot)
        return pending.map(Decision.deliver) ?? .review
    }

    mutating func resume() {
        if case .discarded = self { return }
        self = .collecting(nil)
    }
}

@MainActor
final class ScrollCaptureSession {
    enum Event {
        case hint(String)
        case review(String)
        case cancelled(String?)
        case renderFailed
        case copyCurrent(EditorCopySession.Request, CaptureOverlayView)
        case deliver(CapturedScreenshot, CaptureDelivery, CGRect)
    }

    let controller: ScrollCaptureController
    private weak var overlay: CaptureOverlayController?
    private weak var view: CaptureOverlayView?
    private var confirmation = ScrollConfirmation.collecting(nil)
    private let makeDelivery: (CaptureToolbarAction) -> CaptureDelivery?
    private let onEvent: (ScrollCaptureSession, Event) -> Void

    init(
        region: CGRect, screen: NSScreen, preferences: CapturePreferences,
        overlay: CaptureOverlayController, view: CaptureOverlayView,
        makeDelivery: @escaping (CaptureToolbarAction) -> CaptureDelivery?,
        onEvent: @escaping (ScrollCaptureSession, Event) -> Void
    ) {
        self.overlay = overlay
        self.view = view
        self.makeDelivery = makeDelivery
        self.onEvent = onEvent
        controller = ScrollCaptureController(
            region: region,
            screen: screen,
            interval: preferences.scrollCaptureInterval > 0
                ? preferences.scrollCaptureInterval
                : ScrollCaptureController.defaultInterval,
            includeCursor: false,
            maxFrames: preferences.scrollCaptureMaxFrames
        )

        overlay.onScrollToggleAuto = { [weak self] in self?.toggleAuto() }
        overlay.onScrollStop = { [weak self] in self?.controller.finish() }
        overlay.onScrollConfirm = { [weak self] in self?.request(.copyClosing) }
        overlay.onScrollResume = { [weak self] in self?.resume() }
        overlay.onScrollAction = { [weak self] action in self?.request(action) }
        overlay.onScrollCopyCurrent = { [weak self] annotations in self?.copyCurrent(annotations) }
        overlay.onScrollRegionCommitted = { [weak self] rect, _ in self?.controller.updateRegion(rect) }
        overlay.onScrollControlWheel = { [weak self] event in self?.controller.forwardControlWheel(event) }
        overlay.onScrollWheel = { [weak self] event in self?.controller.forwardWheel(event) }

        // The overlay is click-through for the whole scrolling session, so the
        // page keeps the wheel; the viewfinder's own window stays clickable.
        // The page's pid is what lets activation travel with the transparency:
        // a wheel is delivered to the *active* app, so the page has to own it
        // for the rest of the session.
        controller.onPassthrough = { [weak self] enabled in
            self?.overlay?.setScrollPassthrough(
                enabled,
                targetPID: self?.controller.targetPID
            )
        }
        // The viewfinder tells the session how big a band it needs, so the
        // pixel work composes exactly the pixels the pod draws instead of the
        // whole stitched image.
        controller.setPreviewBandSize(view.scrollBandSize)
        view.onScrollPreviewSizeChanged = { [weak controller] size in
            controller?.setPreviewBandSize(size)
        }
        controller.onHint = { [weak self] hint in
            self?.overlay?.setScrollHint(hint)
            if let self, let hint { self.onEvent(self, .hint(hint)) }
        }
        controller.onUpdate = { [weak self] preview, grew, autoScrolling in
            guard let self else { return }
            self.overlay?.updateScrollPreview(
                preview: preview,
                phase: grew ? .capturing : .empty,
                autoScrolling: autoScrolling
            )
        }
        if let rawDump = ProcessInfo.processInfo.environment["UNSEEN_SCROLL_DUMP"],
           !rawDump.isEmpty {
            let directory = URL(fileURLWithPath: rawDump, isDirectory: true)
            try? FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            var dumpIndex = 0
            controller.onFrame = { image, outcome, overlap in
                DebugLog.log("scroll: frame \(dumpIndex) outcome=\(outcome) overlap=\(overlap)")
                if let data = NSBitmapImageRep(cgImage: image)
                    .representation(using: .png, properties: [:]) {
                    try? data.write(to: directory.appendingPathComponent(
                        String(format: "frame-%03d.png", dumpIndex)))
                }
                dumpIndex += 1
            }
        }
        controller.onFinish = { [weak self] image, scale, frames in
            self?.completed(CapturedScreenshot(image: image, scale: scale), frames: frames)
        }
        controller.onCancel = { [weak self] reason in
            guard let self else { return }
            self.onEvent(self, .cancelled(reason))
        }
    }

    func start() {
        DebugLog.log(
            "scroll: session begin region=\(NSStringFromRect(controller.region)) "
                + "screen=\(controller.screen.localizedName)"
        )
        controller.start()
    }

    func abandon() {
        confirmation = .discarded
        controller.abandon()
        overlay = nil
        view = nil
    }

    private func toggleAuto() {
        guard controller.isRunning else { return }
        if controller.isAutoScrolling { controller.stopAutoScroll() }
        else { controller.startAutoScroll() }
    }

    private func resume() {
        guard controller.canResume else {
            DebugLog.log("scroll: resume refused (frame/height ceiling reached)")
            NSSound.beep()
            return
        }
        confirmation.resume()
        onEvent(self, .hint("继续滚动：长图会接着变长"))
        DebugLog.log("scroll: resume after finish")
        controller.resume()
    }

    /// The box moves immediately, while the sampler waits for the drag to
    /// settle. Only start a copy when both describe the same pixels.
    private func copyCurrent(_ annotations: [Annotation]) {
        guard let view, let local = view.committedRect,
              CaptureOverlayController.globalRect(local, on: controller.screen) == controller.region else { return }
        let revision = view.selectionRevision
        let generation = controller.generation
        let scale = max(controller.screen.backingScaleFactor, 1)
        let isCurrent = { @MainActor [weak self] in
            guard let self else { return false }
            return controller.generation == generation && self.view?.selectionRevision == revision
        }
        let request = EditorCopySession.Request(isCurrent: isCurrent, render: { [weak self, controller] in
            let image = await controller.snapshot()
            try Task.checkCancellation()
            guard let self, isCurrent() else { throw CancellationError() }
            guard let image else {
                NSSound.beep()
                throw CancellationError()
            }
            let raw = CapturedScreenshot(image: image, scale: scale)
            guard let shot = self.flatten(raw, annotations: annotations) else { throw CancellationError() }
            return shot
        })
        onEvent(self, .copyCurrent(request, view))
    }

    func request(_ action: CaptureToolbarAction) {
        // Freeze the request before finish() can yield to the final frame.
        switch confirmation.request(makeDelivery(action)) {
        case .stop:
            // A finish already composing its final frame ignores this call.
            controller.finish()
        case .deliver(let delivery): deliver(delivery)
        case .ignore, .wait, .review: break
        }
    }

    private func completed(_ shot: CapturedScreenshot, frames: Int) {
        let decision = confirmation.completed(shot)
        guard decision != .ignore else { return }
        guard view != nil, let overlay else {
            onEvent(self, .cancelled("滚动截图的选区已丢失。"))
            return
        }
        let resumable = controller.canResume
        overlay.presentScrollResult(shot.image, resumable: resumable)
        if case .deliver(let delivery) = decision {
            deliver(delivery)
            return
        }
        let size = shot.pointSize
        let dimensions = "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
        onEvent(self, .review("长图 \(dimensions) · 空格拷贝，回车保存"))
        DebugLog.log("scroll: awaiting confirmation frames=\(frames) size=\(dimensions) resumable=\(resumable)")
    }

    private func deliver(_ delivery: CaptureDelivery) {
        guard case .editing(let raw) = confirmation else { return }
        guard let view else {
            onEvent(self, .cancelled("滚动截图的选区已丢失。"))
            return
        }
        // Re-flatten on every retry so edits after Save As cancellation count.
        guard let shot = flatten(raw, annotations: view.finishAnnotationEditing()) else { return }
        onEvent(self, .deliver(shot, delivery, controller.region))
    }

    private func flatten(_ raw: CapturedScreenshot, annotations: [Annotation]) -> CapturedScreenshot? {
        let region = controller.region
        guard let image = AnnotationRenderer.flattened(
            base: raw.image, annotations: annotations, referencePointSize: region.size,
            viewportHeight: Int((region.height * raw.scale).rounded())
        ) else {
            onEvent(self, .renderFailed)
            return nil
        }
        return CapturedScreenshot(image: image, scale: raw.scale)
    }
}
