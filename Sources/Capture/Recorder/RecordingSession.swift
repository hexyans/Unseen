import AppKit
import Observation

/// Once the first frame has arrived the session needs only these stream controls.
@MainActor
protocol ActiveRecording: AnyObject {
    var state: RecordingState { get }
    var streamError: String? { get }
    var warning: String? { get }
    var audioLevels: RecordingAudioLevels { get }
    var onStateChange: ((RecordingState) -> Void)? { get set }
    var onStreamInterrupted: (() -> Void)? { get set }
    func elapsedText(at date: Date) -> String
    func pause() -> Bool
    func resume() -> Bool
    func stop(date: Date) async throws -> RecordingResult
    func cancel() async throws
}

extension ScreenRecorder: ActiveRecording {}

/// Owns the stream and both forms of recording HUD through setup and finalization.
/// The application coordinator retains ownership of shared tools and focus.
@MainActor
@Observable
final class RecordingSession {
    enum Event {
        case started(String)
        case changed(RecordingState, String)
        case dismissed(CaptureOverlayController)
        case discarding
        case cancelled
        case saved(RecordingResult, interruption: String?)
        case failed(Error, title: String)
    }

    private let setStopKey: ((() -> Void)?) -> Void
    private let onEvent: (Event) -> Void
    private var recorder: (any ActiveRecording)?
    // Both HUDs are interactive before the stream returns its first frame.
    private enum StartupAction { case pause, stop }
    private var startupAction: StartupAction?
    private var startTask: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var finishing = false
    private(set) var privacyScreenActive = false
    private(set) var displayID: CGDirectDisplayID?
    private(set) var indicator: RecordingIndicatorController?
    private(set) var overlay: CaptureOverlayController?
    private(set) var state: RecordingState = .idle
    private(set) var elapsedText = "00:00"

    var isBusy: Bool { startTask != nil || finishing }
    var isActive: Bool { recorder?.state.isActive == true }

    init(
        setStopKey: @escaping ((() -> Void)?) -> Void = { stop in
            if let stop { GlobalHotKeyCenter.shared.registerRecordingStop(stop) }
            else { GlobalHotKeyCenter.shared.unregisterRecordingStop() }
        },
        onEvent: @escaping (Event) -> Void
    ) {
        self.setStopKey = setStopKey
        self.onEvent = onEvent
    }

    func start(
        screen: NSScreen, region: CGRect?, overlay: CaptureOverlayController?,
        configuration: RecordingConfiguration, directory: @escaping () -> URL
    ) {
        guard !isBusy, !isActive else { return }
        // The selector doubles as the HUD. Order the standalone HUD in before
        // ScreenCaptureKit takes its snapshot of windows to exclude.
        self.overlay = overlay
        if overlay == nil {
            let indicator = RecordingIndicatorController()
            indicator.onStop = { [weak self] in self?.stop() }
            indicator.onPauseToggle = { [weak self] in self?.togglePause() }
            indicator.onCancel = { [weak self] in self?.cancel() }
            indicator.show(state: .recording, elapsedText: "00:00")
            self.indicator = indicator
        }
        begin(displayID: screen.displayID, region: region) {
            try await Task.sleep(for: .milliseconds(150))
            let recorder = ScreenRecorder()
            let url = try await recorder.start(
                screen: screen, region: region, configuration: configuration,
                directory: directory()
            )
            DebugLog.log(
                "recording: started \(url.lastPathComponent) points="
                + "\(Int((region ?? screen.frame).width))×\(Int((region ?? screen.frame).height)) "
                + "pixels=\(Int(recorder.pixelSize.width))×\(Int(recorder.pixelSize.height)) "
                + "format=\(configuration.format.rawValue) fps=\(configuration.effectiveFrameRate) "
                + "systemAudio=\(recorder.systemAudioActive) mic=\(recorder.microphoneActive)"
            )
            return recorder
        }
    }

    /// Cancelling setup dismisses the HUD immediately, but keeps the session
    /// busy until the underlying stream has finished unwinding.
    @discardableResult
    func begin(
        displayID: CGDirectDisplayID, region: CGRect?,
        startStream: @escaping @MainActor () async throws -> any ActiveRecording
    ) -> Task<Void, Never>? {
        guard !isBusy, !isActive else { return nil }
        self.displayID = displayID
        state = .recording
        elapsedText = "00:00"
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                startupAction = nil
                startTask = nil
                if recorder?.streamError != nil { stop() }
            }
            do {
                let stream = try await startStream()
                if Task.isCancelled {
                    try await stream.cancel()
                    finishCancellation()
                    return
                }
                recorder = stream
                stream.onStateChange = { [weak self, weak stream] state in
                    guard let self, let stream, self.recorder === stream else { return }
                    self.apply(state)
                }
                stream.onStreamInterrupted = { [weak self, weak stream] in
                    guard let self, let stream, self.recorder === stream else { return }
                    self.stop()
                }
                if startupAction == .stop {
                    // A valid first frame is now available. Reuse normal stop
                    // without starting the camera, key display or ticker.
                    await finishRecording(stream).value
                    return
                }
                registerStopIfVisible()
                if startupAction != .pause || !stream.pause() { apply(.recording) }
                startTicker()
                onEvent(.started(stream.warning ?? (region == nil ? "开始录制整屏" : "开始录制选定区域")))
            } catch is CancellationError {
                finishCancellation()
            } catch {
                fail(error, title: "录屏失败")
            }
        }
        return startTask
    }

    @discardableResult
    func stop() -> Task<Void, Never>? {
        if let startTask, !startTask.isCancelled, recorder == nil, state.isActive {
            startupAction = .stop
            return startTask
        }
        guard let recorder, recorder.state.isActive, !isBusy else {
            DebugLog.log("recording: stop ignored, not recording")
            return nil
        }
        return finishRecording(recorder)
    }

    private func finishRecording(_ recorder: any ActiveRecording) -> Task<Void, Never> {
        beginFinishing()
        let interruption = recorder.streamError
        return Task { @MainActor [weak self] in
            guard let self else { return }
            defer { finishing = false }
            do {
                let result = try await recorder.stop(date: Date())
                self.recorder = nil
                state = .finished
                elapsedText = ScreenRecorder.elapsedText(result.elapsed)
                hideDecorations()
                onEvent(.saved(result, interruption: interruption))
                onEvent(.changed(.finished, elapsedText))
                DebugLog.log(
                    "recording: saved \(result.url.path) elapsed="
                    + String(format: "%.2f", result.elapsed)
                    + "s frames=\(result.framesWritten) dropped=\(result.framesDropped)"
                )
            } catch {
                if let interruption {
                    fail(RecordingError.interrupted("\(interruption)\n\(error.localizedDescription)"), title: "录屏中断")
                } else {
                    fail(error, title: "录屏失败")
                }
            }
        }
    }

    @discardableResult
    func cancel() -> Task<Void, Never>? {
        guard !finishing else { return nil }
        if let startTask {
            guard !startTask.isCancelled else { return startTask }
            guard state.isActive else { return nil }
            startTask.cancel()
            elapsedText = "00:00"
            apply(.idle)
            onEvent(.discarding)
            return startTask
        }
        guard let recorder, recorder.state.isActive else { return nil }
        beginFinishing()
        elapsedText = "00:00"
        apply(.idle)
        onEvent(.discarding)
        return Task { @MainActor [weak self] in
            guard let self else { return }
            defer { finishing = false }
            do {
                try await recorder.cancel()
                finishCancellation()
            } catch {
                fail(error, title: "无法删除未完成的录像")
            }
        }
    }

    private func beginFinishing() {
        finishing = true
        setStopKey(nil)
        ticker?.cancel()
        ticker = nil
    }

    private func finishCancellation() {
        recorder = nil
        elapsedText = "00:00"
        if state != .idle { apply(.idle) }
        onEvent(.cancelled)
    }

    private func fail(_ error: Error, title: String) {
        recorder = nil
        apply(.idle)
        onEvent(.failed(error, title: title))
    }

    func togglePause() {
        if let startTask, !startTask.isCancelled, recorder == nil, state.isActive {
            if startupAction != .stop { startupAction = startupAction == .pause ? nil : .pause }
            return
        }
        guard let recorder, !isBusy else { return }
        if recorder.state == .paused { _ = recorder.resume() }
        else { _ = recorder.pause() }
    }

    func setPrivacyScreenActive(_ active: Bool) {
        privacyScreenActive = active
        if active { setStopKey(nil) }
        else if isActive, !finishing { registerStopIfVisible() }
    }

    private func registerStopIfVisible() {
        guard !privacyScreenActive, let recorder else { return }
        // A queued Return may outlive its registration or the stream it belonged to.
        setStopKey { [weak self, weak recorder] in
            guard let self, let recorder, self.recorder === recorder, !self.privacyScreenActive else { return }
            self.stop()
        }
    }

    private func apply(_ next: RecordingState) {
        state = next
        if next.isActive {
            elapsedText = recorder?.elapsedText(at: Date()) ?? elapsedText
            indicator?.update(state: next, elapsedText: elapsedText)
            overlay?.updateRecordingHUD(state: next, elapsedText: elapsedText)
        } else {
            hideDecorations()
        }
        onEvent(.changed(next, elapsedText))
    }

    private func hideDecorations() {
        setStopKey(nil)
        displayID = nil
        indicator?.hide()
        indicator = nil
        if let overlay {
            self.overlay = nil
            overlay.finishRecordingSession()
            onEvent(.dismissed(overlay))
        }
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled, self?.tick() == true {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func tick() -> Bool {
        guard let recorder, recorder.state.isActive else { return false }
        let text = recorder.elapsedText(at: Date())
        let levels = recorder.audioLevels
        indicator?.updateAudio(levels)
        overlay?.updateRecordingAudio(levels)
        if elapsedText != text {
            elapsedText = text
            indicator?.update(state: state, elapsedText: text)
            overlay?.updateRecordingHUD(state: state, elapsedText: text)
            onEvent(.changed(state, text))
        }
        return true
    }
}
