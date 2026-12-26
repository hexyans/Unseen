import AppKit
import Observation

/// The capture entry points exposed by the hotkey, menu and capture page.
///
/// `.window` is iShot's **confirmation** window mode: it opens the region
/// overlay in a window-only state (hover highlight, single click confirms).
/// The zero-UI instant shot stays separate: `⌃⌥⌘W` /
/// `InstantCaptureKind.window` never presents an overlay.
enum CaptureMode: String, CaseIterable, Identifiable, Sendable {
    case region
    case window
    case fullScreen

    var id: String { rawValue }

    var title: String {
        switch self {
        // iShot 的叫法：框选截图就叫「截图」；窗口/全屏保留原本的两字段。
        case .region: "截图"
        case .window: "窗口截图"
        case .fullScreen: "全屏截图"
        }
    }

    var symbol: String {
        switch self {
        case .region: "rectangle.dashed"
        case .window: "macwindow.on.rectangle"
        case .fullScreen: "rectangle.inset.filled"
        }
    }

    var detail: String {
        switch self {
        case .region:
            "拖拽框选区域，方向键逐个像素微调。空格拷贝，回车保存，Esc 或右键退出。"
        case .window:
            "悬停高亮光标下的窗口，单击即截图，Esc 或右键退出。"
        case .fullScreen:
            "直接截取鼠标所在屏幕，不显示覆盖层。"
        }
    }

    /// One short line for the capture page's mode column.
    var shortDetail: String {
        switch self {
        case .region: "框选任意区域"
        case .window: "截图光标下的窗口"
        case .fullScreen: "整屏直接拷贝"
        }
    }
}

/// Dispatches capture modes and coordinates overlays and user feedback.
@MainActor
@Observable
final class CaptureCoordinator {
    private let deliveryService: CaptureDeliveryService
    private let settings: AppSettings
    private let capturePasteboard: any CapturePasteboard
    private let frontmostPID: () -> pid_t?
    private let editorCopy = EditorCopySession()
    private var overlay: CaptureOverlayController? {
        didSet { if oldValue !== overlay { editorCopy.cancel() } }
    }
    /// Retained while the instant-capture confirmation ring fades out.
    private var instantCue: InstantCaptureCueController?
    /// Retained while the OCR result card is on screen; closing it releases.
    private var ocrWindow: OCRResultWindowController?
    private var ocrTask: Task<Void, Never>?
    /// One scrolling-capture session at a time.
    private var scroll: ScrollCaptureSession?
    /// Present only while a delayed screenshot counts down.
    private var delayController: DelayCountdownController?

    @ObservationIgnored private lazy var recording = RecordingSession { [weak self] event in
        self?.handleRecordingEvent(event)
    }
    var recordingState: RecordingState { recording.state }
    var recordingElapsedText: String { recording.elapsedText }

    /// Present only while the colour picker is on screen.
    private var colorPicker: ColorPickerController?
    /// Present only while keys should be shown on screen.
    private var keyDisplay: KeyDisplayController?
    /// Present only while the 套壳 / 美化 preview is open.
    private var beautifyWindow: BeautifyWindowController?
    /// Present only while the camera picture-in-picture is on screen.
    private var cameraOverlay: CameraOverlayController?
    /// True when the camera was started by a recording rather than the menu, so
    /// stopping the recording also removes it.
    private var cameraAutoStarted = false

    /// Status-bar mirror, wired by `AppDelegate`. Called on every tick while a
    /// session is live and once on each transition.
    @ObservationIgnored var onRecordingChanged: ((RecordingState, String) -> Void)?

    /// True while acquiring or delivering a capture, so another hotkey cannot
    /// stack two captures.
    private var captureInProgress = false
    var isBusy: Bool { captureInProgress || recording.isBusy || ocrTask != nil }
    /// Short human-readable result for the capture page / debug log.
    private(set) var lastMessage: String?
    private(set) var lastErrorMessage: String?
    @ObservationIgnored var saveDestinationForTesting: (() -> URL?)?
    @ObservationIgnored var errorPresenterForTesting: ((Error) -> Void)?

    init(settings: AppSettings, pasteboard: any CapturePasteboard = NSPasteboard.general,
         pin: ((NSImage, CGRect?) -> Bool)? = nil,
         frontmostPID: @escaping () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }) {
        self.settings = settings
        capturePasteboard = pasteboard
        self.frontmostPID = frontmostPID
        deliveryService = CaptureDeliveryService(settings: settings, copy: { try $0.copy(to: pasteboard) }, pin: pin)
    }

    var screenRecordingGranted: Bool {
        ScreenCapture.hasScreenRecordingPermission
    }

    // MARK: - Entry points

    /// Which surface each mode uses. Pure, so the self test can prove the
    /// routing without starting a ScreenCaptureKit capture.
    enum CaptureEntry: Equatable {
        /// Region overlay with drag selection (and the single-click window path).
        case regionOverlay
        /// iShot's confirmation window mode: the same overlay, but window-only —
        /// hover highlights the window under the pointer, one click captures it,
        /// Esc / right-click leaves. No rectangle, no drag.
        case windowOverlay
        /// Direct full-screen capture with no overlay (`fullScreen`).
        case directScreen
    }

    static func entry(for mode: CaptureMode) -> CaptureEntry {
        switch mode {
        case .region: .regionOverlay
        // `窗口截图` is a *confirmation* surface, not the instant hot key.
        // `⌃⌥⌘W` stays on `instant(.window)`; the two share the picker, not the
        // UI. This is the split the user asked for: one silent, one confirmed.
        case .window: .windowOverlay
        case .fullScreen: .directScreen
        }
    }

    /// The three modes all present a surface now; the zero-UI instant path is
    /// `startInstant` and is reached only from `⌃⌥⌘W` / `⌃⌥⌘F`.
    @discardableResult
    func start(_ mode: CaptureMode) -> Task<InstantCaptureResult, Never>? {
        guard !isBusy, overlay == nil, delayController == nil else {
            DebugLog.log("capture: ignored \(mode.rawValue), already busy")
            return nil
        }

        guard ensureScreenAccess() else { return nil }
        switch Self.entry(for: mode) {
        case .regionOverlay:
            DebugLog.log("capture: start mode=\(mode.rawValue)")
            presentOverlay(mode: .region, prefill: nil)
            return nil

        case .windowOverlay:
            DebugLog.log("capture: start mode=\(mode.rawValue) (window confirmation overlay)")
            presentOverlay(mode: .region, prefill: nil, startsInWindowPick: true)
            return nil

        case .directScreen:
            DebugLog.log("capture: start mode=\(mode.rawValue)")
            captureFullScreenNow()
            return nil
        }
    }

    func cancel() {
        if let task = ocrTask {
            task.cancel()
            ocrTask = nil
            lastMessage = "已取消文字识别"
        }
        closeScrollOverlay()
        stopKeyDisplaySession()
        restoreFocusAfterCapture()
    }

    /// True while a selection surface is on screen. The instant path must leave
    /// this false from start to finish; the self test asserts it.
    var isOverlayPresenting: Bool { overlay != nil }

    // MARK: - Instant capture (no UI)

    /// Capture immediately, with no overlay, no confirmation and no focus
    /// change. The returned task finishes after the pasteboard has been written
    /// (and, when enabled, the ring has been ordered in), so the self test can
    /// await the whole path.
    ///
    /// `pointer` and `candidates` are test seams: production passes neither, so
    /// the pointer comes from `NSEvent.mouseLocation` and the window stack from
    /// `CGWindowListCopyWindowInfo`.
    @discardableResult
    func startInstant(
        _ kind: InstantCaptureKind,
        pointer: CGPoint? = nil,
        candidates: [WindowCandidate]? = nil
    ) -> Task<InstantCaptureResult, Never>? {
        guard !isBusy, overlay == nil, delayController == nil else {
            DebugLog.log("instant: ignored \(kind.rawValue), another capture surface is busy")
            NSSound.beep()
            return nil
        }

        guard ScreenCapture.hasScreenRecordingPermission || ScreenCapture.requestScreenRecordingPermission() else {
            let error = CaptureError.screenRecordingDenied
            let failure = refuseInstant(kind, message: error.localizedDescription, error: error)
            return Task { failure }
        }

        captureInProgress = true
        DebugLog.log(
            "instant: start \(kind.rawValue) pointer="
            + NSStringFromPoint(pointer ?? NSEvent.mouseLocation)
        )

        return Task { @MainActor [weak self] in
            guard let self else { return InstantCaptureResult.failure(kind) }
            defer { self.captureInProgress = false }
            do {
                let session = InstantCaptureSession(preferences: settings.capture)
                let frame = try await session.capture(kind, pointer: pointer, candidates: candidates)
                return try await deliverInstant(frame, kind: kind)
            } catch {
                return refuseInstant(kind, message: error.localizedDescription, error: error)
            }
        }
    }

    private func deliverInstant(
        _ frame: InstantCaptureSession.Frame, kind: InstantCaptureKind
    ) async throws -> InstantCaptureResult {
        let shot = frame.shot
        let point = frame.point
        let windowNumber = frame.windowNumber
        let soundEnabled = settings.capture.instantCaptureSound
        let cueEnabled = settings.capture.instantCaptureVisualCue
        let saved = try await deliveryService.deliverInstant(shot)

        if soundEnabled {
            if let sound = NSSound(named: NSSound.Name("Grab")) {
                sound.play()
            } else {
                NSSound.beep()
            }
        }

        if cueEnabled, let screen = InstantCaptureSession.screen(under: point) {
            let cue = InstantCaptureCueController()
            cue.show(at: point, on: screen, windowFrame: frame.windowFrame)
            instantCue = cue
            // Drop the reference once the window has closed; the controller
            // closes itself after `duration`.
            Task { @MainActor [weak self] in
                try? await Task.sleep(
                    nanoseconds: UInt64((InstantCaptureCueController.duration + 0.15) * 1e9)
                )
                guard let self, self.instantCue === cue else { return }
                self.instantCue = nil
            }
        }

        let size = shot.pointSize
        let dimensions = "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
        lastErrorMessage = nil
        lastMessage = "已拷贝 \(dimensions)"
        DebugLog.log(
            "instant: delivered kind=\(kind.rawValue) "
            + "window=\(windowNumber.map(String.init) ?? "-") "
            + "pixels=\(shot.image.width)×\(shot.image.height) "
            + "saved=\(saved?.lastPathComponent ?? "-")"
        )
        return InstantCaptureResult(
            kind: kind,
            shot: shot,
            windowNumber: windowNumber,
            savedURL: saved,
            error: nil
        )
    }

    /// Failure feedback for the instant path: log + short beep, never a modal.
    private func refuseInstant(
        _ kind: InstantCaptureKind,
        message: String,
        error: Error?
    ) -> InstantCaptureResult {
        lastMessage = nil
        lastErrorMessage = message
        DebugLog.log("instant: \(kind.rawValue) refused: \(message)")
        NSSound.beep()
        return .failure(kind, error: error)
    }

    /// Hotkey entry point for OCR: draw a box, recognise it immediately.
    ///
    /// Deliberately not a `CaptureMode`: OCR is a *delivery* choice, not a
    /// different selection model, and adding it to the mode enum would change
    /// the capture page and every switch that handles modes.
    func startOCR() {
        guard !isBusy, overlay == nil, delayController == nil else {
            DebugLog.log("capture: ignored OCR, already busy")
            return
        }
        guard ensureScreenAccess() else { return }
        DebugLog.log("capture: start OCR")
        presentOverlay(
            mode: .region,
            prefill: nil,
            autoConfirmOnSelectionEnd: true,
            windowPickEnabled: false
        )
    }

    // MARK: - 套壳 / 美化截图

    /// Draw a region (reusing the normal overlay), then hand the pixels to the
    /// beautify preview window instead of copying them straight away.
    func startBeautify() {
        guard !isBusy, overlay == nil, scroll == nil, delayController == nil else {
            DebugLog.log("capture: ignored beautify, already busy")
            return
        }
        guard ensureScreenAccess() else { return }
        DebugLog.log("capture: start beautify selection")
        presentOverlay(
            mode: .region,
            prefill: nil,
            autoConfirmOnSelectionEnd: true,
            autoConfirmAsBeautify: true,
            windowPickEnabled: false
        )
    }

    private func beginBeautify(_ rect: CGRect, snapshot: CapturedScreenshot?) {
        if let snapshot {
            presentBeautify(snapshot)
            return
        }
        guard let screen = Self.screen(containing: rect) else {
            report(CaptureError.noDisplay)
            return
        }
        captureInProgress = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.captureInProgress = false }
            do {
                // Same compositor settle as every other capture path.
                try await Task.sleep(nanoseconds: 140_000_000)
                let shot = try await ScreenCapture.captureArea(
                    rect,
                    on: screen,
                    includeCursor: self.settings.capture.cursor
                )
                self.presentBeautify(shot)
            } catch {
                self.report(error, title: "套壳截图失败")
            }
        }
    }

    private func presentBeautify(_ shot: CapturedScreenshot) {
        // A second invocation replaces the first preview instead of stacking
        // windows, mirroring the OCR result card.
        beautifyWindow?.close()
        beautifyWindow = nil

        let controller = BeautifyWindowController(shot: shot)
        controller.onClose = { [weak self] in
            self?.beautifyWindow = nil
            // The preview was the only reason this app held activation.
            self?.restoreFocusAfterCapture()
        }
        beautifyWindow = controller
        controller.show()
        // `show()` activates for its own window; keep the settings page behind
        // the app that was in front, exactly like the capture overlay does.
        OverlayActivation.activate()
        lastErrorMessage = nil
        lastMessage = "套壳预览：调整留白 / 圆角 / 阴影后拷贝或保存"
        playCaptureSoundIfEnabled()
        DebugLog.log(
            "beautify: opening preview for \(shot.image.width)×\(shot.image.height) px"
        )
    }

    // MARK: - 摄像头画中画

    /// Menu entry: show the camera now, or hide it if it is already visible.
    func toggleCameraOverlay() {
        if cameraOverlay != nil {
            stopCameraOverlay()
            lastMessage = "摄像头画中画已关闭"
        } else if startCameraOverlay(auto: false) {
            lastMessage = "摄像头画中画已开启，可拖动，右下角可缩放"
        }
    }

    /// Start the camera panel. Returns `false` (without an alert) when macOS
    /// has not granted camera access; the settings page is where the user is
    /// told and offered the Settings shortcut.
    @discardableResult
    func startCameraOverlay(auto: Bool) -> Bool {
        guard cameraOverlay == nil else { return true }
        let recordingScreen = recording.displayID.flatMap { id in NSScreen.screens.first { $0.displayID == id } }
        guard let screen = recordingScreen ?? Self.screenUnderMouse() else {
            lastMessage = "找不到可用的屏幕。"
            return false
        }

        let controller = CameraOverlayController()
        let started = controller.start(
            position: settings.tools.cameraOverlayPositionValue,
            size: settings.tools.cameraOverlaySizeValue,
            visibleFrame: screen.visibleFrame
        )
        guard started else {
            lastMessage = controller.lastFailureReason ?? "无法开启摄像头画中画。"
            DebugLog.log("camera: overlay not started: \(lastMessage ?? "-")")
            return false
        }
        cameraOverlay = controller
        if auto { cameraAutoStarted = true }
        return true
    }

    func stopCameraOverlay() {
        cameraOverlay?.stop()
        cameraOverlay = nil
        cameraAutoStarted = false
    }

    /// Settings page hook: the switch/position/size changed.
    func applyCameraSettings() {
        if !settings.tools.cameraOverlayEnabled {
            if cameraOverlay != nil { stopCameraOverlay() }
            return
        }
        if let cameraOverlay {
            guard let screen = cameraOverlay.panel?.screen ?? Self.screenUnderMouse() else { return }
            cameraOverlay.updatePlacement(
                position: settings.tools.cameraOverlayPositionValue,
                size: settings.tools.cameraOverlaySizeValue,
                visibleFrame: screen.visibleFrame
            )
        } else if recordingState.isActive {
            _ = startCameraOverlay(auto: true)
        }
    }

    // MARK: - Scrolling capture

    /// Repeated presses select, stop, then confirm the current result.
    func startScroll() {
        guard !captureInProgress else { return }
        if let scroll {
            if scroll.controller.isRunning {
                DebugLog.log("capture: stop scroll (hotkey)")
                scroll.controller.finish()
            } else {
                DebugLog.log("capture: confirm scroll result (hotkey)")
                scroll.request(.copyClosing)
            }
            return
        }
        guard !isBusy, overlay == nil, delayController == nil else {
            DebugLog.log("capture: ignored scroll, already busy")
            return
        }
        guard ensureScreenAccess() else { return }
        DebugLog.log("capture: start scroll selection")
        presentOverlay(
            mode: .region,
            prefill: nil,
            autoConfirmOnSelectionEnd: true,
            autoConfirmAsScroll: true,
            // Scrolling capture is a **drawn box only**. Selecting a whole window
            // and scrolling it sounds convenient, but a window brings its own
            // pinned chrome — title bar, sidebar, status bar — and every one of
            // those makes the stitch ambiguous. The region path is the one that
            // works, so the window path is gone rather than half-working.
            windowPickEnabled: false
        )
    }

    private func beginScroll(_ rect: CGRect, screen: NSScreen, view: CaptureOverlayView) {
        guard let overlay else { return }
        editorCopy.cancel()
        scroll?.abandon()
        let session = ScrollCaptureSession(
            region: rect, screen: screen, preferences: settings.capture, overlay: overlay, view: view,
            makeDelivery: { [weak self] in self?.makeDelivery($0) }
        ) { [weak self] session, event in
            guard let self, self.scroll === session else { return }
            self.handleScrollEvent(event)
        }
        scroll = session
        session.start()
    }

    private func handleScrollEvent(_ event: ScrollCaptureSession.Event) {
        switch event {
        case .hint(let hint):
            lastMessage = hint
        case .review(let message):
            lastErrorMessage = nil
            lastMessage = message
        case .cancelled(let reason):
            closeScrollOverlay()
            if let reason {
                lastErrorMessage = reason
                lastMessage = nil
                NSSound.beep()
                DebugLog.log("scroll: stopped with message: \(reason)")
            } else {
                lastMessage = "已取消滚动截图"
            }
            restoreFocusAfterCapture()
        case .renderFailed:
            report(AnnotationRenderError())
        case .copyCurrent(let request, let view):
            handleCopyKeeping(request, in: view, message: "已拷贝当前长图（可继续滚动）")
        case .deliver(let shot, let delivery, let region):
            deliverScroll(shot, as: delivery, region: region)
        }
    }

    private func closeScrollOverlay() {
        scroll?.abandon()
        scroll = nil
        if let overlay {
            overlay.close()
            self.overlay = nil
        }
        stopKeyDisplaySession()
        DebugLog.log("scroll: overlay closed")
    }

    private func deliverScroll(
        _ shot: CapturedScreenshot,
        as delivery: CaptureDelivery,
        region: CGRect?
    ) {
        guard !captureInProgress, let surface = overlay, let session = scroll else { return }
        let generation = session.controller.generation
        let isCurrent = {
            self.overlay === surface && self.scroll === session && session.controller.generation == generation
        }
        editorCopy.cancel()
        captureInProgress = true
        surface.suspendScrollControls()
        Task { @MainActor in
            defer { captureInProgress = false }
            do {
                try await deliver(shot, as: delivery, pinFrame: delivery == .pin ? nil : region, isCurrent: isCurrent)
            } catch {
                guard isCurrent() else { return }
                if error is SavePanelCancelled {
                    lastMessage = "已取消保存，可继续编辑长图"
                    lastErrorMessage = nil
                } else {
                    report(error)
                }
                guard isCurrent() else { return }
                surface.restoreScrollControls()
                return
            }
            guard isCurrent() else { return }
            closeScrollOverlay()
            if !delivery.defersFocusToOCR { restoreFocusAfterCapture() }
        }
    }

    // MARK: - Delayed screenshot

    /// Count down, then capture the screen under the mouse (the screen the
    /// countdown HUD is on). Menu-only entry: a delay is a setup step, not a
    /// separate selection model.
    func startDelay() {
        if let delayController {
            DebugLog.log("capture: cancel delay")
            delayController.cancel()
            return
        }
        guard !isBusy, overlay == nil, scroll == nil else {
            DebugLog.log("capture: ignored delay, already busy")
            return
        }
        guard ensureScreenAccess() else { return }

        let screen = Self.screenUnderMouse()
        let controller = DelayCountdownController(
            seconds: settings.capture.timeOfDelayScreenshots,
            screen: screen
        )
        controller.onComplete = { [weak self] in
            guard let self else { return }
            self.delayController = nil
            self.captureFullScreenNow(on: screen)
        }
        controller.onCancel = { [weak self] in
            self?.delayController = nil
            self?.lastMessage = "已取消延时截图"
            DebugLog.log("delay: cancelled")
        }
        delayController = controller
        controller.start()
    }

    // MARK: - Multi-window capture

    /// Highlight every capturable window, let the user click several, then
    /// composite them at their screen positions.
    func startMultiWindow() {
        guard !isBusy, overlay == nil, scroll == nil, delayController == nil else {
            DebugLog.log("capture: ignored multi-window, already busy")
            return
        }
        guard ensureScreenAccess() else { return }
        DebugLog.log("capture: start multi-window selection")
        presentOverlay(mode: .multiWindow, prefill: nil)
    }

    // MARK: - Preset size

    /// Region selection pre-filled with the configured width/height, centred on
    /// the screen under the mouse. Still fully adjustable before confirming.
    func startPreset() {
        guard !isBusy, overlay == nil, scroll == nil, delayController == nil else {
            DebugLog.log("capture: ignored preset, already busy")
            return
        }
        guard ensureScreenAccess() else { return }
        guard let screen = Self.screenUnderMouse() else {
            report(CaptureError.noDisplay)
            return
        }
        let rect = PresetSelection.rect(for: settings.capture.presetCaptureSize, on: screen.frame, scale: screen.backingScaleFactor)
        DebugLog.log(
            "capture: preset \(Int(rect.width))×\(Int(rect.height)) at \(NSStringFromRect(rect))"
        )
        presentOverlay(
            mode: .region,
            prefill: rect,
            screen: screen,
            windowPickEnabled: false
        )
    }

    // MARK: - Screen recording

    /// Hotkey / menu entry: start a region recording, or stop the one already
    /// running. The same key therefore does both jobs.
    ///
    /// Recording now shares the screenshot grammar: press the key, get the
    /// region overlay, drag a box (or click a window, or press F for the whole
    /// screen), then Return / 开始录制. Selecting the full screen in that
    /// overlay is the full-screen recording; there is no separate whole-screen
    /// mode.
    func toggleRecording() {
        if recording.isActive {
            stopRecording()
        } else {
            startRecordingRegion()
        }
    }

    /// Region recording: reuse the region overlay; the confirmed rectangle is
    /// exactly the stream's source rect. Nothing is captured until the user
    /// confirms, so Esc / right-click leaves no file behind.
    func startRecordingRegion() {
        guard !recording.isActive else {
            lastMessage = "正在录制，先停止当前录制。"
            DebugLog.log("recording: ignored region request, already recording")
            return
        }
        guard !isBusy, overlay == nil, scroll == nil, delayController == nil else {
            DebugLog.log("recording: ignored region request, already busy")
            return
        }
        if !ScreenCapture.hasScreenRecordingPermission {
            ScreenCapture.requestScreenRecordingPermission()
        }
        DebugLog.log("recording: start region selection")
        presentOverlay(
            mode: .region,
            prefill: nil,
            recordingMode: true,
            windowPickEnabled: true
        )
    }

    private func startRecording(region: CGRect?, on selectedScreen: NSScreen? = nil) {
        guard !recording.isActive else { return }
        // `overlay` is allowed here: the region selector *is* the recording UI
        // and it deliberately stays open as the recording HUD.
        guard !isBusy,
              colorPicker == nil,
              delayController == nil,
              scroll == nil else {
            DebugLog.log("recording: ignored start, another capture surface is open")
            return
        }
        if !ScreenCapture.hasScreenRecordingPermission {
            ScreenCapture.requestScreenRecordingPermission()
        }
        let targetScreen = selectedScreen ?? region.flatMap { Self.screen(containing: $0) } ?? Self.screenUnderMouse()
        guard let screen = targetScreen else {
            report(CaptureError.noDisplay, title: "录屏失败")
            return
        }

        editorCopy.cancel()
        recording.start(
            screen: screen, region: region, overlay: overlay,
            configuration: settings.recording.configuration,
            directory: { [settings] in settings.captureDirectory }
        )
    }

    /// Self-test hook: the exact path the overlay's 开始录制 button takes.
    /// Exposed (not a second implementation) so the harness can prove the
    /// recording UI appears on start and disappears on stop.
    func startRecordingForTesting(region: CGRect?) {
        startRecording(region: region)
    }

    /// Self-test hook: the selector that the stream was started from, `nil`
    /// when the session did not come from the overlay or has ended.
    var recordingOverlayForTesting: CaptureOverlayController? { recording.overlay }

    /// Self-test hook: the standalone HUD on screen, `nil` when idle (or when
    /// the recording HUD belongs to the overlay).
    var recordingIndicatorForTesting: RecordingIndicatorController? { recording.indicator }

    func stopRecording() { recording.stop() }
    func cancelRecording() { recording.cancel() }
    func toggleRecordingPause() { recording.togglePause() }

    private func handleRecordingEvent(_ event: RecordingSession.Event) {
        switch event {
        case .changed(let state, let elapsed):
            onRecordingChanged?(state, elapsed)
        case .dismissed(let surface):
            if overlay === surface { overlay = nil }
        case .started(let message):
            lastErrorMessage = nil
            startKeyDisplaySessionIfEnabled()
            if settings.tools.cameraOverlayEnabled { _ = startCameraOverlay(auto: true) }
            lastMessage = message
        case .discarding:
            stopRecordingTools()
        case .cancelled:
            stopRecordingTools()
            lastErrorMessage = nil
            lastMessage = "已取消录制，录像已丢弃"
            restoreFocusAfterCapture()
        case .failed(let error, let title):
            stopRecordingTools()
            report(error, title: title)
            restoreFocusAfterCapture()
        case .saved(let result, let interruption):
            stopRecordingTools()
            lastErrorMessage = nil
            lastMessage = "已保存 \(result.url.lastPathComponent)（"
                + "\(ScreenRecorder.elapsedText(result.elapsed))，"
                + "\(Int(result.pixelSize.width))×\(Int(result.pixelSize.height))）"
                + (result.audioWarning.map { "。\($0)" } ?? "")
            if let interruption {
                lastMessage = "录屏已中断，" + (lastMessage ?? "")
                showInterruptedRecording(interruption, result: result)
            } else {
                playCaptureSoundIfEnabled()
            }
            restoreFocusAfterCapture()
        }
    }

    private func stopRecordingTools() {
        stopKeyDisplaySession()
        if cameraAutoStarted { stopCameraOverlay() }
    }

    private func showInterruptedRecording(_ reason: String, result: RecordingResult) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "录屏已中断"
        alert.informativeText = "已保存录到的部分：\(result.url.lastPathComponent)\n\n\(reason)"
            + (result.audioWarning.map { "\n\n\($0)" } ?? "")
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Colour picker

    func startColorPicker() {
        guard colorPicker == nil, ocrTask == nil else {
            DebugLog.log("color picker: ignored, already presenting")
            return
        }
        guard ensureScreenAccess() else { return }
        let controller = prepareColorPicker { [weak self] in self?.playCaptureSoundIfEnabled() }
        controller.present()
    }

    func prepareColorPicker(playSuccessSound: @escaping () -> Void) -> ColorPickerController {
        let controller = ColorPickerController(format: settings.tools.colorPickFormat)
        controller.onPick = { [weak self] color, format in
            guard let self else { return }
            self.colorPicker = nil
            let text = ColorPickerClipboard.copy(color, format: format, to: self.capturePasteboard)
            self.lastErrorMessage = nil
            self.settings.tools.recordPickedColor(color.hex)
            guard let text else {
                self.report(ColorCopyFailure(text: color.string(for: format)), title: "颜色复制失败")
                return
            }
            self.lastMessage = "已复制 \(text)（\(color.rgbString) · \(color.hslString)）"
            playSuccessSound()
            DebugLog.log(
                "color picker: picked \(color.hexString) text=\(text) "
                + "rgb=(\(color.rgbString)) hsl=\(color.hslString)"
            )
        }
        controller.onCancel = { [weak self] in
            self?.colorPicker = nil
            self?.lastErrorMessage = nil
            self?.lastMessage = "已取消取色"
            DebugLog.log("color picker: cancelled")
        }
        colorPicker = controller
        return controller
    }

    // Return must be available to system authentication while the screen is covered.
    func setPrivacyScreenActive(_ active: Bool) {
        overlay?.setPrivacyScreenActive(active)
        recording.setPrivacyScreenActive(active)
        if active {
            stopKeyDisplaySession()
        } else if overlay != nil || recordingState.isActive {
            startKeyDisplaySessionIfEnabled()
        }
    }

    // MARK: - Key display

    /// Best-effort overlay: without Accessibility permission the controller
    /// reports `false` and nothing is shown, with no prompt and no crash.
    private func startKeyDisplaySessionIfEnabled() {
        guard !recording.privacyScreenActive, settings.tools.keyDisplayEnabled else { return }
        guard keyDisplay == nil else { return }
        let controller = KeyDisplayController()
        let installed = controller.start(
            position: settings.tools.keyDisplayPositionValue,
            duration: settings.tools.keyDisplayDuration
        )
        keyDisplay = controller
        if !installed {
            DebugLog.log("key display: listener not installed (permission or settings)")
        }
    }

    private func stopKeyDisplaySession() {
        keyDisplay?.stop()
        keyDisplay = nil
    }

    // MARK: - Overlay

    @discardableResult
    private func presentOverlay(
        mode: CaptureOverlayView.Mode,
        prefill: CGRect?,
        screen: NSScreen? = nil,
        autoConfirmOnSelectionEnd: Bool = false,
        autoConfirmAsScroll: Bool = false,
        recordingMode: Bool = false,
        autoConfirmAsBeautify: Bool = false,
        startsInWindowPick: Bool = false,
        windowPickEnabled: Bool = true,
        panelsForTestingOn testScreen: NSScreen? = nil,
        testSnapshot: CapturedScreenshot? = nil
    ) -> CaptureOverlayController {
        let controller = CaptureOverlayController(
            mode: mode,
            prefilledSelection: prefill,
            showCrosshair: settings.capture.showCrosshair,
            preferredScreen: screen,
            includeCursor: settings.capture.cursor,
            settings: settings,
            autoConfirmOnSelectionEnd: autoConfirmOnSelectionEnd,
            autoConfirmAsScroll: autoConfirmAsScroll,
            recordingMode: recordingMode,
            autoConfirmAsBeautify: autoConfirmAsBeautify,
            startsInWindowPick: startsInWindowPick,
            windowPickEnabled: windowPickEnabled
        )

        controller.onRegionConfirmed = { [weak self, weak controller] rect, annotations, toolbarAction, snapshot in
            guard let self, let controller, self.overlay === controller else { return }
            self.stopKeyDisplaySession()
            self.handleRegion(rect, annotations: annotations, action: toolbarAction, snapshot: snapshot, from: controller)
        }
        controller.onRecordingStarted = { [weak self, weak controller] rect, screen in
            guard let self, let controller, self.overlay === controller else { return }
            // The selector stays visible as the HUD and is excluded from the stream.
            self.startRecording(region: rect, on: screen)
        }
        controller.onRecordingPauseToggle = { [weak self] in
            self?.toggleRecordingPause()
        }
        controller.onRecordingStop = { [weak self] in
            self?.stopRecording()
        }
        controller.onRecordingCancel = { [weak self] in
            self?.cancelRecording()
        }
        controller.onCopyKeeping = { [weak self, weak controller] request, view in
            guard let self, let controller, self.overlay === controller else { return }
            self.handleCopyKeeping(request, in: view, message: "已拷贝并保留（可继续编辑）")
        }
        controller.onWindowsConfirmed = { [weak self, weak controller] selection, snapshot in
            guard let self, let controller, self.overlay === controller else { return }
            self.overlay = nil
            self.stopKeyDisplaySession()
            guard !selection.isEmpty else { return }
            self.captureNow(.windows(selection, snapshot: snapshot))
        }
        controller.onWindowPicked = { [weak self, weak controller] windowID, _, snapshot in
            guard let self, let controller, self.overlay === controller else { return }
            self.overlay = nil
            self.stopKeyDisplaySession()
            self.captureNow(.window(windowID, snapshot: snapshot))
        }
        controller.onScrollSessionStarted = { [weak self, weak controller] rect, screen, view in
            guard let self, let controller, self.overlay === controller else { return }
            self.beginScroll(rect, screen: screen, view: view)
        }
        controller.onScrollClose = { [weak self, weak controller] in
            guard let self, let controller, self.overlay === controller else { return }
            self.closeScrollOverlay()
            self.restoreFocusAfterCapture()
        }
        controller.onBeautifyRegionConfirmed = { [weak self, weak controller] rect, snapshot in
            guard let self, let controller, self.overlay === controller else { return }
            self.overlay = nil
            self.stopKeyDisplaySession()
            self.beginBeautify(rect, snapshot: snapshot)
        }
        controller.onCancelled = { [weak self, weak controller] in
            guard let self, let controller, self.overlay === controller else { return }
            let hadScroll = self.scroll != nil
            self.scroll?.abandon()
            self.scroll = nil
            self.overlay = nil
            self.stopKeyDisplaySession()
            DebugLog.log("capture: cancelled scroll=\(hadScroll)")
            // Esc is a finished capture too: give the keyboard back to the app
            // the user was in instead of keeping our (unshown) main window as
            // the active app.
            OverlayActivation.restoreIfNeeded()
        }

        overlay = controller
        startKeyDisplaySessionIfEnabled()
        if let testScreen {
            // Real panels, real view, real callbacks — only the ScreenCaptureKit
            // backdrop is skipped (the harness has no window server snapshot).
            controller.presentPanelsForTesting(on: testScreen, snapshot: testSnapshot)
        } else {
            controller.present()
        }
        return controller
    }

    /// Drives the standard selection toolbar over a known fixture without a full-display snapshot.
    func presentRegionOverlayForTesting(
        on screen: NSScreen, prefill: CGRect?, windowMode: Bool = false, snapshot: CapturedScreenshot? = nil
    ) -> CaptureOverlayController {
        presentOverlay(mode: .region, prefill: prefill, screen: screen,
                       startsInWindowPick: windowMode, panelsForTestingOn: screen, testSnapshot: snapshot)
    }

    var scrollSessionForTesting: ScrollCaptureController? { scroll?.controller }

    /// Self-test hook: the shipping region-recording entry point with its real
    /// panels and every production callback, for the end-to-end 录制中 test.
    @discardableResult
    func presentRecordingOverlayForTesting(
        on screen: NSScreen,
        prefill: CGRect
    ) -> CaptureOverlayController {
        presentOverlay(
            mode: .region,
            prefill: prefill,
            screen: screen,
            recordingMode: true,
            windowPickEnabled: true,
            panelsForTestingOn: screen
        )
    }

    @discardableResult
    func handleCopyKeeping(
        _ request: EditorCopySession.Request, in view: CaptureOverlayView, message: String
    ) -> Task<Void, Never>? {
        guard !isBusy else { return nil }
        return editorCopy.start(request, using: deliveryService) { [weak self, weak view] in
            guard let self else { return }
            view?.setCopyFailureHint(nil)
            lastErrorMessage = nil
            lastMessage = message
            playCaptureSoundIfEnabled()
            DebugLog.log("capture: copy-keeping")
        } onError: { [weak self, weak view] error in
            guard let self else { return }
            guard error is ScreenshotCopyFailure else { report(error); return }
            lastMessage = nil
            lastErrorMessage = error.localizedDescription
            view?.setCopyFailureHint(lastErrorMessage)
        }
    }

    private func handleRegion(
        _ rect: CGRect,
        annotations: [Annotation],
        action: CaptureToolbarAction,
        snapshot: CapturedScreenshot?,
        from surface: CaptureOverlayController
    ) {
        guard let delivery = makeDelivery(action) else {
            surface.restoreRegionEditing()
            return
        }

        DebugLog.log(
            "capture: region \(NSStringFromRect(rect)) action=\(action.rawValue) "
            + "annotations=\(annotations.count)"
        )
        editorCopy.cancel()
        captureInProgress = true
        Task { @MainActor in
            defer { captureInProgress = false }
            let session = RegionCaptureSession(surface: surface, isCurrent: { self.overlay === surface })
            let outcome = await session.confirm(rect, annotations: annotations, snapshot: snapshot) { shot in
                try await deliver(shot, as: delivery, pinFrame: rect, isCurrent: session.isCurrent)
            } onError: { error in
                if error is SavePanelCancelled {
                    lastMessage = "已取消保存，可继续编辑"
                    lastErrorMessage = nil
                } else {
                    report(error)
                }
            }
            guard overlay === surface else { return }
            switch outcome {
            case .delivered:
                overlay = nil
                // OCR handles focus when it knows whether a card needs it.
                if !delivery.defersFocusToOCR { restoreFocusAfterCapture() }
            case .resumed:
                startKeyDisplaySessionIfEnabled()
            case .abandoned:
                break
            }
        }
    }

    /// Hand the keyboard back after a capture has been delivered.
    ///
    /// Wait until delivery so AppKit can handle any save panel or temporary
    /// result with the capture session's focus intact.
    /// A no-op when the capture was started from an already-active app (there
    /// is nothing to hand back).
    private func restoreFocusAfterCapture() {
        OverlayActivation.restoreIfNeeded()
    }

    private func captureFullScreenNow(on target: NSScreen? = nil) {
        guard let screen = target ?? Self.screenUnderMouse() else {
            report(CaptureError.noDisplay)
            return
        }
        captureNow(.fullScreen(screen))
    }

    private func captureNow(_ session: DirectCaptureSession) {
        captureInProgress = true
        Task { @MainActor in
            defer {
                restoreFocusAfterCapture()
                captureInProgress = false
            }
            do {
                let result = try await session.capture(includeCursor: { settings.capture.cursor })
                try await deliver(result.shot, as: .copy, pinFrame: result.frame)
            } catch {
                report(error, title: session.errorTitle)
            }
        }
    }

    // MARK: - Delivery

    func makeDelivery(_ action: CaptureToolbarAction) -> CaptureDelivery? {
        CaptureDelivery(action: action, ocr: makeOCRRequest)
    }

    func makeOCRRequest() -> OCRRequest {
        OCRRequest(
            clipboardRevision: capturePasteboard.changeCount,
            autoCopy: settings.tools.ocrAutoCopy,
            frontmostPID: frontmostPID()
        )
    }

    private func deliver(
        _ shot: CapturedScreenshot,
        as delivery: CaptureDelivery,
        pinFrame: CGRect?,
        isCurrent: () -> Bool = { true }
    ) async throws {
        let result = try await deliveryService.deliver(
            shot, as: delivery, pinFrame: pinFrame, isCurrent: isCurrent, chooseDestination: askForSaveURL
        )
        guard isCurrent() else { throw CancellationError() }
        lastErrorMessage = nil
        switch result {
        case .recognize(let raw, let request):
            presentOCR(for: raw, request: request)
        case .savedWithoutCopy(let url):
            // Do not reopen the editor and invite a duplicate save.
            report(ScreenshotCopyFailure(savedURL: url), title: "拷贝失败")
        case .completed(let message):
            lastMessage = message
            playCaptureSoundIfEnabled()
            DebugLog.log("capture: delivered \(String(describing: delivery)) \(message)")
        }
    }

    func saveScreenshotForTesting(_ shot: CapturedScreenshot, chooseLocation: Bool = false) async throws {
        try await deliver(shot, as: chooseLocation ? .saveAs : .save, pinFrame: nil)
    }

    /// Recognition has its own lifetime, independent of the capture task.
    private func presentOCR(for shot: CapturedScreenshot, request: OCRRequest) {
        let languages = TextRecognition.languages(for: settings.tools.ocrLanguage)
        let barcodes = settings.tools.ocrDetectBarcodes
        let image = shot.image
        startOCR(request, recognize: {
            TextRecognition.recognize(in: image, languages: languages, detectsBarcodes: barcodes)
        }, showResult: { [weak self] items, presentation in
            self?.showOCRResult(items, presentation: presentation)
        })
    }

    enum OCRPresentation {
        case active, passive, copyFailed
    }

    @discardableResult
    func startOCR(
        _ request: OCRRequest,
        recognize: @escaping @Sendable () -> [RecognizedItem],
        showResult: @escaping ([RecognizedItem], OCRPresentation) -> Void
    ) -> Task<Void, Never> {
        ocrTask?.cancel()
        ocrWindow?.onClose = nil
        ocrWindow?.close()
        ocrWindow = nil
        lastErrorMessage = nil
        lastMessage = "正在识别文字…"
        let worker = Task.detached(priority: .userInitiated, operation: recognize)
        let task = Task { [weak self] in
            let items = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            // A cancelled (or replaced) job owns neither the new task slot,
            // clipboard nor focus. Even an already-running Vision request may
            // finish after its capture was cancelled.
            guard !Task.isCancelled, let self else { return }
            self.ocrTask = nil
            self.finishOCR(items, request: request, showResult: showResult)
        }
        ocrTask = task
        return task
    }

    func recognizeForTesting(_ shot: CapturedScreenshot) -> Task<Void, Never>? {
        presentOCR(for: shot, request: makeOCRRequest())
        return ocrTask
    }

    private func finishOCR(
        _ items: [RecognizedItem], request: OCRRequest,
        showResult: ([RecognizedItem], OCRPresentation) -> Void
    ) {
        guard !items.isEmpty else {
            lastMessage = "没有识别到文字或二维码"
            NSSound.beep()
            DebugLog.log("ocr: no results")
            // Nothing stays on screen: the capture is over.
            restoreFocusAfterCapture()
            return
        }

        let model = OCRResultModel(items: items)
        let barcodes = model.barcodeCount
        let summary = "\(items.count - barcodes) 段文字" + (barcodes > 0 ? " · \(barcodes) 个条码" : "")

        // Join potentially lengthy text before the last revision check.
        let textToCopy = request.autoCopy && settings.tools.ocrAutoCopy ? model.text : nil
        let superseded = capturePasteboard.changeCount != request.clipboardRevision
        if let textToCopy, !superseded {
            guard capturePasteboard.writeText(textToCopy) else {
                lastMessage = nil
                lastErrorMessage = "识别结果复制失败，请重试。"
                showResult(items, .copyFailed)
                return
            }
            lastMessage = "已复制 \(summary)"
            DebugLog.log("ocr: auto-copied \(items.count) item(s)")
            // No result card is going to stay on screen, so hand the keyboard
            // back now instead of leaving the app active with no front window.
            restoreFocusAfterCapture()
            playCaptureSoundIfEnabled()
            return
        }

        // If a newer copy won, keep the result available without taking focus.
        let activating = !superseded && request.canActivate(currentPID: frontmostPID())
        lastMessage = superseded && request.autoCopy ? "剪贴板已更新，请手动复制识别结果" : "识别到 \(summary)"
        showResult(items, activating ? .active : .passive)
        playCaptureSoundIfEnabled()
    }

    /// Only an active card owns the capture's focus until it closes. A passive
    /// card can outlive another capture and must never release its session.
    func prepareOCRResult(
        _ items: [RecognizedItem], presentation: OCRPresentation,
        restoreFocus: @escaping @MainActor () -> Void
    ) -> OCRResultWindowController {
        let controller = OCRResultWindowController(
            items: items, pasteboard: capturePasteboard, copyFailed: presentation == .copyFailed
        )
        controller.onClose = { [weak self, weak controller] in
            guard let self, let controller, self.ocrWindow === controller else { return }
            self.ocrWindow = nil
            DebugLog.log("ocr: result window closed")
            if presentation == .active { restoreFocus() }
        }
        ocrWindow = controller
        if presentation != .active { restoreFocus() }
        return controller
    }

    private func showOCRResult(_ items: [RecognizedItem], presentation: OCRPresentation) {
        let activating = presentation == .active
        let controller = prepareOCRResult(items, presentation: presentation, restoreFocus: OverlayActivation.restoreIfNeeded)
        // Recognition can outlast an app switch. Keep another application's
        // keyboard focus if the user moved on while Vision was running.
        controller.show(activating: activating)
        if activating { OverlayActivation.activate() }
        DebugLog.log("ocr: \(items.count) item(s)")
    }

    private func askForSaveURL(format: ScreenshotFormat) -> URL? {
        if let saveDestinationForTesting { return saveDestinationForTesting() }
        let panel = NSSavePanel()
        panel.title = "保存截图"
        panel.canCreateDirectories = true
        panel.directoryURL = settings.captureDirectory
        panel.nameFieldStringValue = format.name().fileName
        panel.allowedContentTypes = [format == .jpg ? .jpeg : .png]

        // The panel is the only window that should come forward; the app's own
        // background windows stay where the capture found them.
        OverlayActivation.activate()
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private func playCaptureSoundIfEnabled() {
        guard settings.capture.sound else { return }
        if let sound = NSSound(named: NSSound.Name("Grab")) {
            sound.play()
        } else {
            NSSound.beep()
        }
    }

    // MARK: - Errors

    private func ensureScreenAccess() -> Bool {
        guard ScreenCapture.hasScreenRecordingPermission || ScreenCapture.requestScreenRecordingPermission() else {
            report(CaptureError.screenRecordingDenied)
            return false
        }
        return true
    }

    private func report(_ error: Error, title: String = "截图失败") {
        let message = error.localizedDescription
        lastErrorMessage = message
        lastMessage = nil
        DebugLog.log("capture: error \(message)")
        if let errorPresenterForTesting {
            errorPresenterForTesting(error)
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")

        var permissionDenied = false
        if case CaptureError.screenRecordingDenied = error {
            permissionDenied = true
        }
        if permissionDenied {
            alert.addButton(withTitle: "打开系统设置")
        }

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if permissionDenied, response == .alertSecondButtonReturn {
            ScreenCapture.openScreenRecordingSettings()
        }
    }

    // MARK: - Geometry helpers

    static func screen(containing rect: CGRect) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }
            ?? NSScreen.screens.first { !$0.frame.intersection(rect).isEmpty }
            ?? NSScreen.main
    }

    private static func screenUnderMouse() -> NSScreen? {
        InstantCaptureSession.screen(under: NSEvent.mouseLocation)
    }
}
