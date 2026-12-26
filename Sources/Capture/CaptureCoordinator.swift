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

/// What to do with the pixels once they exist.
private enum CaptureDelivery {
    case copy
    case save
    case saveAs
    case pin
    case ocr

    init?(action: CaptureToolbarAction) {
        switch action {
        case .copyClosing: self = .copy
        case .save: self = .save
        case .saveAs: self = .saveAs
        case .pin: self = .pin
        case .ocr: self = .ocr
        // These actions belong to the live editor or recording overlay.
        case .record, .scroll, .copyKeeping, .cancel: return nil
        }
    }
}

/// Entry orchestration: mode dispatch, overlay lifecycle, pixel delivery.
///
/// The only type that knows about all three modes. It talks to `ScreenCapture`
/// for pixels, `CaptureOverlayController` for selection, and `Pinboard` /
/// `NSPasteboard` / the file system for delivery.
@MainActor
@Observable
final class CaptureCoordinator {
    private let model: AppModel?
    private let settings: AppSettings
    private let capturePasteboard: NSPasteboard
    private var overlay: CaptureOverlayController?
    /// Retained while the instant-capture confirmation ring fades out.
    private var instantCue: InstantCaptureCueController?
    /// Retained while the OCR result card is on screen; closing it releases.
    private var ocrWindow: OCRResultWindowController?
    private var ocrTask: Task<Void, Never>?
    /// One scrolling-capture session at a time.
    private var scroll: ScrollCaptureSession?
    /// Present only while a delayed screenshot counts down.
    private var delayController: DelayCountdownController?

    /// One recording session at a time. `nil` while idle.
    private var recorder: ScreenRecorder?
    private var recordingDisplayID: CGDirectDisplayID?
    private var recordingIndicator: RecordingIndicatorController?
    /// 录制中: the region selector that confirmed the stream. It stays on screen
    /// as the recording UI (mask, border, handles, size chip, crosshair) with
    /// its toolbar replaced by the recording HUD; this reference is what lets
    /// stop/failure close it again.
    private var recordingOverlay: CaptureOverlayController?
    private var recordingStartTask: Task<Void, Never>?
    private var recordingTicker: Task<Void, Never>?
    private var recordingIsFinishing = false
    /// Mirrors the recorder's state for the status bar, menu and capture page.
    private(set) var recordingState: RecordingState = .idle
    private(set) var recordingElapsedText = "00:00"
    /// Present only while the colour picker is on screen.
    private var colorPicker: ColorPickerController?
    /// Present only while keys should be shown on screen.
    private var keyDisplay: KeyDisplayController?
    private var privacyScreenActive = false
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

    /// True while ScreenCaptureKit is working, so a second hotkey press cannot
    /// stack two captures.
    private var captureInProgress = false
    var isBusy: Bool { captureInProgress || recordingIsFinishing || ocrTask != nil }
    /// Short human-readable result for the capture page / debug log.
    private(set) var lastMessage: String?
    private(set) var lastErrorMessage: String?
    @ObservationIgnored var saveDestinationForTesting: (() -> URL?)?
    @ObservationIgnored var errorPresenterForTesting: ((Error) -> Void)?

    init(model: AppModel) {
        self.model = model
        self.settings = model.settings
        self.capturePasteboard = .general
    }

    /// Test-only entry: the instant path needs preferences and pixels, not the
    /// clipboard history. Keeping the model optional lets the self test drive
    /// the real coordinator without opening the user's database or starting the
    /// pasteboard monitor.
    init(settings: AppSettings, pasteboard: NSPasteboard = .general) {
        self.capturePasteboard = pasteboard
        self.model = nil
        self.settings = settings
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
            return await self.performInstant(
                kind,
                pointer: pointer,
                candidates: candidates
            )
        }
    }

    /// The whole instant pipeline: pick the target, acquire pixels, deliver.
    /// Never creates a selection window and never runs a modal alert.
    private func performInstant(
        _ kind: InstantCaptureKind,
        pointer: CGPoint?,
        candidates: [WindowCandidate]?
    ) async -> InstantCaptureResult {
        let point = pointer ?? NSEvent.mouseLocation

        // If the history panel was just hidden by the caller, give the window
        // server one frame so it cannot be sampled into the shot. 60 ms is well
        // below perceptible latency and only happens on this path.
        try? await Task.sleep(nanoseconds: 60_000_000)

        var windowNumber: Int?
        var windowFrame: CGRect?
        let shot: CapturedScreenshot

        do {
            switch kind {
            case .window:
                let stack: ScreenCapture.WindowStack = candidates.map {
                    ScreenCapture.WindowStack(
                        candidates: $0,
                        screenHeight: Self.screen(under: point)?.frame.height ?? 0
                    )
                } ?? ScreenCapture.instantWindowStack()

                let outcome = WindowPicker.pick(
                    at: point,
                    candidates: stack.candidates,
                    ownPID: ProcessInfo.processInfo.processIdentifier,
                    ownCapturableWindowNumbers: OwnWindowCapture.capturableWindowNumbers,
                    screenHeight: stack.screenHeight,
                    probe: { ScreenCapture.windowContentProbe(for: $0) }
                )

                DebugLog.log(
                    "instant: \(stack.candidates.count) on-screen windows, "
                    + "screenHeight=\(Int(stack.screenHeight))"
                )
                for row in outcome.rows {
                    DebugLog.log(
                        "instant:   #\(row.windowNumber) "
                        + "\(row.ownerName.isEmpty ? "?" : row.ownerName) "
                        + "\(row.windowName.isEmpty ? "" : "\"\(row.windowName)\" ")"
                        + "layer=\(row.layer) "
                        + "bounds=\(NSStringFromRect(row.bounds)) "
                        + "→ \(row.reject?.rawValue ?? "SELECTED")"
                    )
                }

                // iShot never falls back to the screen here: `getImageWindowUnderMouse`
                // always answers with a window or with nothing at all, and
                // `screenShotFromWindowID:` returns nil rather than a desktop
                // shot. Capturing the whole display when the pointer is over a
                // regular application window is precisely the bug this
                // replaces, so the miss is reported instead of hidden.
                guard let target = outcome.pick else {
                    DebugLog.log("instant: no window under \(NSStringFromPoint(point)) — refusing")
                    throw CaptureError.windowNotFound
                }

                DebugLog.log(
                    "instant: picked #\(target.candidate.windowNumber) "
                    + "owner=\(target.candidate.ownerName) "
                    + "title=\(target.candidate.windowName) "
                    + "layer=\(target.candidate.layer) "
                    + "rect=\(NSStringFromRect(target.rect)) trimmed=\(target.trimmed)"
                )
                if let id = target.isolatedWindowID {
                    shot = try await ScreenCapture.captureWindow(id, includeCursor: settings.capture.cursor)
                } else {
                    guard let screen = Self.screen(under: point) else { throw CaptureError.noDisplay }
                    shot = try await ScreenCapture.captureArea(target.rect, on: screen, includeCursor: settings.capture.cursor)
                }
                windowNumber = target.candidate.windowNumber
                windowFrame = target.rect

            case .fullScreen:
                guard let screen = Self.screen(under: point) else {
                    throw CaptureError.noDisplay
                }
                shot = try await ScreenCapture.captureFullScreen(
                    screen,
                    includeCursor: settings.capture.cursor
                )
            }
        } catch {
            return refuseInstant(kind, message: error.localizedDescription, error: error)
        }

        return deliverInstant(
            shot,
            kind: kind,
            windowNumber: windowNumber,
            windowFrame: windowFrame,
            point: point
        )
    }

    /// Clipboard + optional file + restrained feedback. No annotations exist on
    /// this path, so the pixels are copied as captured.
    private func deliverInstant(
        _ shot: CapturedScreenshot,
        kind: InstantCaptureKind,
        windowNumber: Int?,
        windowFrame: CGRect?,
        point: CGPoint
    ) -> InstantCaptureResult {
        let clipboard = ScreenshotExport(decorated(shot))
        clipboard.copy(to: capturePasteboard)

        var saved: URL?
        if settings.capture.instantCaptureAlsoSave {
            do {
                // A dark shadow already has an opaque backdrop, even on the clipboard.
                let format = screenshotFormat
                let needsWhite = format == .jpg && !settings.capture.screenshotDecoration.usesDarkBackground
                let export = needsWhite ? ScreenshotExport(decorated(shot, opaqueBackground: .white)) : clipboard
                saved = try export.saveNew(in: settings.captureDirectory, format: format)
            } catch {
                // Saving is a side effect; never lose the clipboard copy over it.
                DebugLog.log("instant: save failed: \(error.localizedDescription)")
            }
        }

        if settings.capture.instantCaptureSound {
            if let sound = NSSound(named: NSSound.Name("Grab")) {
                sound.play()
            } else {
                NSSound.beep()
            }
        }

        if settings.capture.instantCaptureVisualCue, let screen = Self.screen(under: point) {
            let cue = InstantCaptureCueController()
            cue.show(at: point, on: screen, windowFrame: windowFrame)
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
        let recordingScreen = recordingDisplayID.flatMap { id in NSScreen.screens.first { $0.displayID == id } }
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
        scroll?.abandon()
        let session = ScrollCaptureSession(
            region: rect, screen: screen, preferences: settings.capture, overlay: overlay, view: view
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
        case .copyCurrent(let shot):
            ScreenshotExport(decorated(shot)).copy(to: capturePasteboard)
            lastErrorMessage = nil
            lastMessage = "已拷贝当前长图（可继续滚动）"
            playCaptureSoundIfEnabled()
            DebugLog.log("scroll: copy-current \(shot.image.width)×\(shot.image.height)")
        case .deliver(let shot, let action, let region):
            deliverScroll(shot, action: action, region: region)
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
        action: CaptureToolbarAction,
        region: CGRect?
    ) {
        guard let delivery = CaptureDelivery(action: action), let surface = overlay, let session = scroll else { return }
        surface.suspendScrollControls()
        do {
            try deliver(shot, as: delivery, pinFrame: delivery == .pin ? nil : region)
        } catch is SavePanelCancelled {
            guard overlay === surface, scroll === session else { return }
            lastMessage = "已取消保存，可继续编辑长图"
            lastErrorMessage = nil
            surface.restoreScrollControls()
            return
        } catch {
            guard overlay === surface, scroll === session else { return }
            report(error)
            guard overlay === surface, scroll === session else { return }
            surface.restoreScrollControls()
            return
        }
        guard overlay === surface, scroll === session else { return }
        closeScrollOverlay()
        if delivery != .ocr {
            restoreFocusAfterCapture()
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
        if recorder?.isActive == true {
            stopRecording()
        } else {
            startRecordingRegion()
        }
    }

    /// Region recording: reuse the region overlay; the confirmed rectangle is
    /// exactly the stream's source rect. Nothing is captured until the user
    /// confirms, so Esc / right-click leaves no file behind.
    func startRecordingRegion() {
        guard recorder?.isActive != true else {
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
        guard recorder?.isActive != true else { return }
        // `overlay` is allowed here: the region selector *is* the recording UI
        // and it deliberately stays open (it is `recordingOverlay` below).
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

        // The overlay (mask, border, handles, HUD) must already be on screen
        // before the stream's content filter is built, otherwise
        // `SCContentFilter(excludingWindows:)` cannot keep it out of the video.
        //
        // When the stream came from the region selector, that selector has
        // already frozen itself and parked the HUD on the toolbar's frame. The
        // standalone HUD is only for callers that start without an overlay.
        recordingDisplayID = screen.displayID
        recordingOverlay = overlay
        if overlay == nil {
            let indicator = RecordingIndicatorController()
            indicator.onStop = { [weak self] in self?.stopRecording() }
            indicator.onPauseToggle = { [weak self] in self?.toggleRecordingPause() }
            indicator.onCancel = { [weak self] in self?.cancelRecording() }
            indicator.show(state: .recording, elapsedText: "00:00")
            recordingIndicator = indicator
        }
        recordingState = .recording
        recordingElapsedText = "00:00"

        let configuration = settings.recording.configuration
        captureInProgress = true
        recordingStartTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.recordingStartTask = nil
                self.captureInProgress = false
                if self.recorder?.streamError != nil { self.stopRecording() }
            }
            // Let the window server actually order the HUD in: the stream's
            // own-window exclusion is a snapshot, and a panel that has not
            // reached the window server yet would be left out of it.
            do {
                try await Task.sleep(nanoseconds: 150_000_000)
                let recorder = ScreenRecorder()
                let url = try await recorder.start(
                    screen: screen,
                    region: region,
                    configuration: configuration,
                    directory: self.settings.captureDirectory
                )
                self.recorder = recorder
                recorder.onStateChange = { [weak self] state in
                    self?.applyRecordingState(state)
                }
                recorder.onStreamInterrupted = { [weak self] in self?.stopRecording() }
                // Wait for the first frame so setup and permission prompts keep Return.
                self.registerRecordingStopIfVisible()
                self.lastErrorMessage = nil
                self.recordingState = .recording
                self.recordingElapsedText = "00:00"
                self.applyRecordingState(.recording)
                self.startKeyDisplaySessionIfEnabled()
                self.startRecordingTicker()
                if self.settings.tools.cameraOverlayEnabled {
                    _ = self.startCameraOverlay(auto: true)
                }
                if let warning = recorder.warning {
                    self.lastMessage = warning
                } else {
                    self.lastMessage = region == nil ? "开始录制整屏" : "开始录制选定区域"
                }
                DebugLog.log(
                    "recording: started \(url.lastPathComponent) points="
                    + "\(Int((region ?? screen.frame).width))×\(Int((region ?? screen.frame).height)) "
                    + "pixels=\(Int(recorder.pixelSize.width))×\(Int(recorder.pixelSize.height)) "
                    + "format=\(configuration.format.rawValue) fps=\(configuration.effectiveFrameRate) "
                    + "systemAudio=\(recorder.systemAudioActive) mic=\(recorder.microphoneActive)"
                )
                self.onRecordingChanged?(.recording, "00:00")
            } catch is CancellationError {
                self.finishRecordingCancellation()
            } catch {
                self.recorder = nil
                self.recordingState = .idle
                self.hideRecordingDecorations()
                self.stopKeyDisplaySession()
                self.report(error, title: "录屏失败")
                self.restoreFocusAfterCapture()
            }
        }
    }

    /// Self-test hook: the exact path the overlay's 开始录制 button takes.
    /// Exposed (not a second implementation) so the harness can prove the
    /// recording UI appears on start and disappears on stop.
    func startRecordingForTesting(region: CGRect?) {
        startRecording(region: region)
    }

    /// Self-test hook: the selector that the stream was started from, `nil`
    /// when the session did not come from the overlay or has ended.
    var recordingOverlayForTesting: CaptureOverlayController? { recordingOverlay }

    /// Self-test hook: the standalone HUD on screen, `nil` when idle (or when
    /// the recording HUD belongs to the overlay).
    var recordingIndicatorForTesting: RecordingIndicatorController? { recordingIndicator }

    /// Stop the running session and save the file. Safe to call twice: the
    /// second call is a logged no-op.
    func stopRecording() {
        guard let recorder, recorder.isActive, !recordingIsFinishing, recordingStartTask == nil else {
            DebugLog.log("recording: stop ignored, not recording")
            return
        }
        GlobalHotKeyCenter.shared.unregisterRecordingStop()
        recordingTicker?.cancel()
        recordingTicker = nil
        recordingIsFinishing = true
        let interruption = recorder.streamError
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.recordingIsFinishing = false }
            do {
                let result = try await recorder.stop()
                self.recorder = nil
                self.recordingState = .finished
                self.recordingElapsedText = ScreenRecorder.elapsedText(result.elapsed)
                self.hideRecordingDecorations()
                self.stopKeyDisplaySession()
                if self.cameraAutoStarted { self.stopCameraOverlay() }
                self.lastErrorMessage = nil
                self.lastMessage = "已保存 \(result.url.lastPathComponent)（"
                    + "\(ScreenRecorder.elapsedText(result.elapsed))，"
                    + "\(Int(result.pixelSize.width))×\(Int(result.pixelSize.height))）"
                    + (result.audioWarning.map { "。\($0)" } ?? "")
                if let interruption {
                    self.lastMessage = "录屏已中断，" + (self.lastMessage ?? "")
                    self.showInterruptedRecording(interruption, result: result)
                } else {
                    self.playCaptureSoundIfEnabled()
                }
                self.onRecordingChanged?(.finished, self.recordingElapsedText)
                DebugLog.log(
                    "recording: saved \(result.url.path) elapsed="
                    + String(format: "%.2f", result.elapsed)
                    + "s frames=\(result.framesWritten) dropped=\(result.framesDropped)"
                )
                self.restoreFocusAfterCapture()
            } catch {
                self.recorder = nil
                self.recordingState = .idle
                self.hideRecordingDecorations()
                self.stopKeyDisplaySession()
                if self.cameraAutoStarted { self.stopCameraOverlay() }
                if let interruption {
                    self.report(RecordingError.interrupted("\(interruption)\n\(error.localizedDescription)"), title: "录屏中断")
                } else {
                    self.report(error, title: "录屏失败")
                }
                self.restoreFocusAfterCapture()
            }
        }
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

    /// Cancel even during setup, including while the system asks for microphone access.
    func cancelRecording() {
        if let recordingStartTask {
            recordingStartTask.cancel()
            recordingElapsedText = "00:00"
            applyRecordingState(.idle)
            stopKeyDisplaySession()
            return
        }
        guard let recorder, recorder.isActive, !recordingIsFinishing else { return }
        recordingTicker?.cancel()
        recordingTicker = nil
        recordingIsFinishing = true
        if cameraAutoStarted { stopCameraOverlay() }
        recordingElapsedText = "00:00"
        applyRecordingState(.idle)
        stopKeyDisplaySession()
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.recordingIsFinishing = false }
            do {
                try await recorder.cancel()
                self.finishRecordingCancellation()
            } catch {
                self.recorder = nil
                self.report(error, title: "无法删除未完成的录像")
                self.restoreFocusAfterCapture()
            }
        }
    }

    private func finishRecordingCancellation() {
        recorder = nil
        recordingElapsedText = "00:00"
        applyRecordingState(.idle)
        stopKeyDisplaySession()
        lastErrorMessage = nil
        lastMessage = "已取消录制，录像已丢弃"
        restoreFocusAfterCapture()
    }

    /// Pause / resume from the floating HUD. Paused time is not part of the
    /// file's duration; see `ScreenRecorder`.
    func toggleRecordingPause() {
        guard let recorder, !recordingIsFinishing else { return }
        if recorder.state == .paused {
            recorder.resume()
        } else {
            recorder.pause()
        }
        recordingElapsedText = recorder.elapsedText()
        applyRecordingState(recorder.state)
    }

    private func applyRecordingState(_ state: RecordingState) {
        recordingState = state
        switch state {
        case .recording, .paused:
            recordingElapsedText = recorder?.elapsedText() ?? recordingElapsedText
            recordingIndicator?.update(state: state, elapsedText: recordingElapsedText)
            recordingOverlay?.updateRecordingHUD(
                state: state,
                elapsedText: recordingElapsedText
            )
        case .finished, .idle:
            hideRecordingDecorations()
        }
        onRecordingChanged?(state, recordingElapsedText)
    }

    /// Tear down the recording UI together: the HUD and the overlay that hosts
    /// it exist only while a session is live, so every exit path (stop,
    /// failure, cancel) goes through here.
    private func hideRecordingDecorations() {
        GlobalHotKeyCenter.shared.unregisterRecordingStop()
        recordingDisplayID = nil
        recordingIndicator?.hide()
        recordingIndicator = nil
        recordingOverlay?.finishRecordingSession()
        recordingOverlay = nil
        overlay = nil
    }

    private func startRecordingTicker() {
        recordingTicker?.cancel()
        recordingTicker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let recorder = self.recorder, recorder.isActive else { return }
                let text = recorder.elapsedText()
                let levels = recorder.audioLevels
                self.recordingIndicator?.updateAudio(levels)
                self.recordingOverlay?.updateRecordingAudio(levels)
                if self.recordingElapsedText != text {
                    self.recordingElapsedText = text
                    self.recordingIndicator?.update(state: self.recordingState, elapsedText: text)
                    self.recordingOverlay?.updateRecordingHUD(state: self.recordingState, elapsedText: text)
                    self.onRecordingChanged?(self.recordingState, text)
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    // MARK: - Colour picker

    func startColorPicker() {
        guard colorPicker == nil, ocrTask == nil else {
            DebugLog.log("color picker: ignored, already presenting")
            return
        }
        guard ensureScreenAccess() else { return }
        let controller = ColorPickerController(format: settings.tools.colorPickFormat)
        controller.onPick = { [weak self] color, text in
            guard let self else { return }
            self.colorPicker = nil
            self.lastErrorMessage = nil
            self.settings.tools.recordPickedColor(color.hex)
            self.lastMessage = "已复制 \(text)（\(color.rgbString) · \(color.hslString)）"
            self.playCaptureSoundIfEnabled()
            DebugLog.log(
                "color picker: picked \(color.hexString) text=\(text) "
                + "rgb=(\(color.rgbString)) hsl=\(color.hslString)"
            )
        }
        controller.onCancel = { [weak self] in
            self?.colorPicker = nil
            self?.lastMessage = "已取消取色"
            DebugLog.log("color picker: cancelled")
        }
        colorPicker = controller
        controller.present()
    }

    private func registerRecordingStopIfVisible() {
        guard !privacyScreenActive else { return }
        GlobalHotKeyCenter.shared.registerRecordingStop { [weak self] in self?.stopRecording() }
    }

    // Return must be available to the system authentication prompt. Preserve
    // the recording itself and the user's key-display preference throughout.
    func setPrivacyScreenActive(_ active: Bool) {
        privacyScreenActive = active
        overlay?.setPrivacyScreenActive(active)
        if active {
            GlobalHotKeyCenter.shared.unregisterRecordingStop()
            stopKeyDisplaySession()
        } else {
            if recorder?.isActive == true, !recordingIsFinishing { registerRecordingStopIfVisible() }
            if overlay != nil || recordingState.isActive { startKeyDisplaySessionIfEnabled() }
        }
    }

    // MARK: - Key display

    /// Best-effort overlay: without Accessibility permission the controller
    /// reports `false` and nothing is shown, with no prompt and no crash.
    private func startKeyDisplaySessionIfEnabled() {
        guard !privacyScreenActive, settings.tools.keyDisplayEnabled else { return }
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
        controller.onRecordingStarted = { [weak self] rect, screen in
            guard let self else { return }
            // Deliberately keeps `overlay`/`recordingOverlay`: the selector is
            // the recording UI. The content filter excludes the selector and HUD.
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
        controller.onCopyKeeping = { [weak self] rect, annotations, shot in
            guard let self else { return }
            self.handleCopyKeeping(rect, annotations: annotations, shot: shot)
        }
        controller.onWindowsConfirmed = { [weak self] selection, snapshot in
            guard let self else { return }
            self.overlay = nil
            self.stopKeyDisplaySession()
            self.captureWindowsNow(selection, snapshot: snapshot)
        }
        controller.onWindowPicked = { [weak self] windowID, _, snapshot in
            guard let self else { return }
            self.overlay = nil
            self.stopKeyDisplaySession()
            self.capturePickedWindowNow(windowID, snapshot: snapshot)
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
        controller.onBeautifyRegionConfirmed = { [weak self] rect, snapshot in
            guard let self else { return }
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

    /// "Copy and keep" never closes the overlay, so it does not go through
    /// `handleRegion`. The controller supplies the pixels (startup snapshot).
    private func handleCopyKeeping(
        _ rect: CGRect,
        annotations: [Annotation],
        shot: CapturedScreenshot?
    ) {
        guard let shot else {
            report(CaptureError.shareableContentUnavailable("无法取得选区的像素"))
            return
        }
        guard let flattened = shot.flattened(annotations: annotations) else {
            report(AnnotationRenderError())
            return
        }
        ScreenshotExport(decorated(flattened)).copy(to: capturePasteboard)
        lastErrorMessage = nil
        lastMessage = "已拷贝并保留（可继续编辑）"
        playCaptureSoundIfEnabled()
        DebugLog.log(
            "capture: copy-keeping \(NSStringFromRect(rect)) annotations=\(annotations.count)"
        )
    }

    private func handleRegion(
        _ rect: CGRect,
        annotations: [Annotation],
        action: CaptureToolbarAction,
        snapshot: CapturedScreenshot?,
        from surface: CaptureOverlayController
    ) {
        guard let delivery = CaptureDelivery(action: action) else {
            surface.restoreRegionEditing()
            return
        }

        DebugLog.log(
            "capture: region \(NSStringFromRect(rect)) action=\(action.rawValue) "
            + "annotations=\(annotations.count)"
        )
        captureInProgress = true
        Task { @MainActor in
            defer { captureInProgress = false }
            guard overlay === surface else { return }
            do {
                let shot = try await surface.pixelsForRegionDelivery(rect, snapshot: snapshot)
                guard overlay === surface else { return }
                // P1a: annotations are baked into the pixels for copy, save and
                // pin alike. The normalised geometry is resolved against the
                // image's pixel size here, so Retina needs no special case.
                guard let flattened = shot.flattened(annotations: annotations) else {
                    throw AnnotationRenderError()
                }
                try deliver(flattened, as: delivery, pinFrame: rect)
                guard overlay === surface else { return }
                surface.close()
                overlay = nil
                // OCR is the one delivery that can keep the session alive for
                // its result card; the card hands focus back when it closes.
                if delivery != .ocr {
                    restoreFocusAfterCapture()
                }
            } catch is SavePanelCancelled {
                guard overlay === surface else { return }
                lastMessage = "已取消保存，可继续编辑"
                lastErrorMessage = nil
                surface.restoreRegionEditing()
                startKeyDisplaySessionIfEnabled()
            } catch {
                guard overlay === surface else { return }
                report(error)
                guard overlay === surface else { return }
                surface.restoreRegionEditing()
                startKeyDisplaySessionIfEnabled()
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
        captureInProgress = true
        Task { @MainActor in
            defer { captureInProgress = false }
            do {
                let shot = try await ScreenCapture.captureFullScreen(
                    screen,
                    includeCursor: settings.capture.cursor
                )
                try deliver(shot, as: .copy, pinFrame: screen.frame)
                restoreFocusAfterCapture()
            } catch {
                report(error)
                restoreFocusAfterCapture()
            }
        }
    }

    /// A single click in the region overlay resolved to this window. Delivers
    /// exactly like a region shot (copy + close) and never opens an editor: the
    /// click itself was the confirmation, so there is nothing left to confirm.
    private func capturePickedWindowNow(_ windowID: CGWindowID, snapshot: CapturedScreenshot?) {
        captureInProgress = true
        Task { @MainActor in
            defer { captureInProgress = false }
            do {
                let shot: CapturedScreenshot
                if let snapshot {
                    shot = snapshot
                } else {
                    shot = try await ScreenCapture.captureWindow(windowID, includeCursor: settings.capture.cursor)
                }
                DebugLog.log(
                    "window-pick: captured window \(windowID) "
                    + "pixels=\(shot.image.width)×\(shot.image.height)"
                )
                try deliver(shot, as: .copy, pinFrame: nil)
                restoreFocusAfterCapture()
            } catch {
                report(error, title: "窗口截图失败")
                restoreFocusAfterCapture()
            }
        }
    }

    /// Capture each selected window separately, then composite them at their
    /// screen positions. Windows are captured one at a time because
    /// `desktopIndependentWindow` is the only filter that reliably leaves out
    /// whatever is stacked above them.
    private func captureWindowsNow(_ selection: [(CGWindowID, CGRect)], snapshot: FrozenWindow?) {
        guard !selection.isEmpty else { return }
        captureInProgress = true
        Task { @MainActor in
            defer { captureInProgress = false }
            do {
                // Let the overlay panels leave the compositor first.
                try await Task.sleep(nanoseconds: 140_000_000)

                let includeCursor = settings.capture.cursor
                let result = try await MultiWindowComposer.capture(selection) { windowID in
                    if let snapshot, let frame = selection.first(where: { $0.0 == windowID })?.1,
                       let shot = snapshot.image(for: windowID, in: frame) {
                        return shot
                    }
                    return try await ScreenCapture.captureWindow(windowID, includeCursor: includeCursor)
                }
                DebugLog.log(
                    "multi-window: composed \(selection.count) window(s) "
                        + "\(result.shot.image.width)×\(result.shot.image.height) px"
                )
                try deliver(result.shot, as: .copy, pinFrame: result.frame)
                restoreFocusAfterCapture()
            } catch {
                report(error)
                restoreFocusAfterCapture()
            }
        }
    }

    // MARK: - Delivery

    // MARK: Export decoration (截图圆角 / 截图阴影)

    private var screenshotFormat: ScreenshotFormat {
        ScreenshotFormat(setting: settings.capture.format)
    }

    /// Applies the user's corner/shadow settings to one export copy of `shot`.
    /// When both effects are off, preserve the original pixels and dimensions.
    private func decorated(
        _ shot: CapturedScreenshot,
        opaqueBackground: NSColor? = nil
    ) -> CapturedScreenshot {
        let decoration = ScreenshotDecorator.exportStyle(settings.capture.screenshotDecoration, for: shot.contour)
        guard decoration.isActive else { return shot }
        let image = ScreenshotDecorator.render(
            shot.image,
            scale: shot.scale,
            decoration: decoration,
            background: opaqueBackground
        )
        DebugLog.log(
            "export: decorated \(shot.image.width)×\(shot.image.height) → "
            + "\(image.width)×\(image.height) radius=\(decoration.cornerRadius) "
            + "shadow=\(decoration.shadowSize)"
        )
        return CapturedScreenshot(image: image, scale: shot.scale)
    }

    /// The pinned panel is sized from the frame, so a padded export needs the
    /// frame grown by the same amount — otherwise the decoration would shrink
    /// the content the user just selected.
    private func pinFrameForPin(
        _ frame: CGRect?,
        shot: CapturedScreenshot,
        export: CapturedScreenshot
    ) -> CGRect? {
        guard let frame,
              shot.pointSize.width > 0,
              export.pointSize != shot.pointSize else { return frame }
        let dx = (export.pointSize.width - shot.pointSize.width) / 2
        let dy = (export.pointSize.height - shot.pointSize.height) / 2
        return CGRect(
            x: frame.minX - dx,
            y: frame.minY - dy,
            width: export.pointSize.width,
            height: export.pointSize.height
        )
    }

    private func deliver(
        _ shot: CapturedScreenshot,
        as delivery: CaptureDelivery,
        pinFrame: CGRect?
    ) throws {
        // 截图 → 保存 & 动作 → 截图圆角 / 截图阴影. Only the export deliveries
        // get the decoration: the overlay already showed the raw pixels, and
        // OCR must keep reading the undecorated text.
        lastErrorMessage = nil

        switch delivery {
        case .copy:
            ScreenshotExport(decorated(shot)).copy(to: capturePasteboard)
            let size = "\(Int(shot.pointSize.width.rounded())) × \(Int(shot.pointSize.height.rounded()))"
            lastMessage = "已拷贝 \(size)"

        case .save, .saveAs:
            let format = screenshotFormat
            let url: URL
            let export = ScreenshotExport(decorated(shot, opaqueBackground: format == .jpg ? .white : nil))
            if delivery == .save {
                url = try export.saveNew(in: settings.captureDirectory, format: format)
            } else {
                guard let selected = askForSaveURL(format: format) else { throw SavePanelCancelled() }
                try export.write(to: selected, format: format)
                url = selected
            }
            if settings.capture.saveAlsoCopy {
                export.copy(to: capturePasteboard)
                lastMessage = "已保存到 \(url.lastPathComponent)，并拷贝到剪贴板"
            } else {
                lastMessage = "已保存到 \(url.lastPathComponent)"
            }

        case .pin:
            guard let model else { throw CaptureError.pinFailed }
            let export = decorated(shot)
            let pinned = model.pinboard.pinImage(
                export.nsImage,
                preferredFrame: pinFrameForPin(pinFrame, shot: shot, export: export)
            )
            guard pinned else { throw CaptureError.pinFailed }
            lastMessage = "已钉在屏幕上"

        case .ocr:
            presentOCR(for: shot)
            return
        }

        playCaptureSoundIfEnabled()
        DebugLog.log("capture: delivered \(String(describing: delivery)) \(lastMessage ?? "")")
    }

    func saveScreenshotForTesting(_ shot: CapturedScreenshot, chooseLocation: Bool = false) throws {
        try deliver(shot, as: chooseLocation ? .saveAs : .save, pinFrame: nil)
    }

    /// The region/scroll delivery finishes synchronously. Recognition has its
    /// own lifetime so the capture's defer cannot release a later OCR job.
    private func presentOCR(for shot: CapturedScreenshot) {
        ocrTask?.cancel()
        ocrWindow?.onClose = nil
        ocrWindow?.close()
        ocrWindow = nil
        let autoCopy = settings.tools.ocrAutoCopy
        let originalFrontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let languages = TextRecognition.languages(for: settings.tools.ocrLanguage)
        let barcodes = settings.tools.ocrDetectBarcodes
        let image = shot.image
        lastMessage = "正在识别文字…"
        let worker = Task.detached(priority: .userInitiated) {
            TextRecognition.recognize(in: image, languages: languages, detectsBarcodes: barcodes)
        }
        ocrTask = Task { [weak self] in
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
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let shouldActivate = OverlayActivation.isFrontmost || (frontmost != nil && frontmost == originalFrontmostPID)
            self.finishOCR(items, autoCopy: autoCopy, activating: shouldActivate)
        }
    }

    func recognizeForTesting(_ shot: CapturedScreenshot) -> Task<Void, Never>? {
        presentOCR(for: shot)
        return ocrTask
    }

    private func finishOCR(_ items: [RecognizedItem], autoCopy: Bool, activating: Bool) {
        guard !items.isEmpty else {
            lastMessage = "没有识别到文字或二维码"
            NSSound.beep()
            DebugLog.log("ocr: no results")
            // Nothing stays on screen: the capture is over.
            restoreFocusAfterCapture()
            return
        }

        let model = OCRResultModel(items: items)

        // 设置 → OCR → 识别后直接复制并关闭: skip the card entirely.
        if autoCopy {
            let pasteboard = capturePasteboard
            pasteboard.clearContents()
            pasteboard.setString(model.text, forType: .string)
            let barcodes = items.filter { $0.kind == .barcode }.count
            let texts = items.count - barcodes
            lastMessage = "已复制 \(texts) 段文字"
                + (barcodes > 0 ? " · \(barcodes) 个条码" : "")
            DebugLog.log("ocr: auto-copied \(items.count) item(s)")
            // No result card is going to stay on screen, so hand the keyboard
            // back now instead of leaving the app active with no front window.
            restoreFocusAfterCapture()
            playCaptureSoundIfEnabled()
            return
        }

        let controller = OCRResultWindowController(items: items)
        controller.onClose = { [weak self, weak controller] in
            guard let self, let controller, self.ocrWindow === controller else { return }
            self.ocrWindow = nil
            DebugLog.log("ocr: result window closed")
            // The card kept the capture's activation session alive; closing it
            // is the end of the capture for focus purposes.
            self.restoreFocusAfterCapture()
        }
        ocrWindow = controller
        // Recognition can outlast an app switch. Keep another application's
        // keyboard focus if the user moved on while Vision was running.
        controller.show(activating: activating)
        if activating { OverlayActivation.activate() }

        let barcodes = items.filter { $0.kind == .barcode }.count
        let texts = items.count - barcodes
        lastMessage = "识别到 \(texts) 段文字" + (barcodes > 0 ? " · \(barcodes) 个条码" : "")
        DebugLog.log("ocr: \(items.count) item(s) text=\(texts) barcode=\(barcodes)")
        playCaptureSoundIfEnabled()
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

    private struct AnnotationRenderError: LocalizedError {
        var errorDescription: String? { "无法将标注合成到图片。请释放一些内存后重试。" }
    }

    private struct SavePanelCancelled: LocalizedError {
        var errorDescription: String? { "已取消保存。" }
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

    /// The screen containing `point` (global AppKit points). Half-open like
    /// `CGRect.contains`, so a point on a shared edge picks the first screen.
    static func screen(under point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private static func screenUnderMouse() -> NSScreen? {
        screen(under: NSEvent.mouseLocation)
    }
}
