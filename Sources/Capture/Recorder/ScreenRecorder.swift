import AVFoundation
import AppKit
import CoreMedia
import ScreenCaptureKit

/// Screen recording through `SCStream` → `AVAssetWriter` (H.264).
///
/// Design notes, because the pause semantics are the whole point:
///
/// * ScreenCaptureKit delivers frames with the system's presentation
///   timestamps. Writing them as-is means a pause shows up in the file as a
///   frozen frame, and the duration grows by the paused time.
/// * This recorder therefore **drops** every frame while paused and, on the
///   first frame after a resume, absorbs the gap (`resumePTS - lastWrittenPTS`)
///   into a running offset. Every sample is re-timed as
///   `source - firstSource - pausedOffset`, so the output timeline only
///   contains active recording time.
/// * `lastWrittenPTS` must be the **source** timestamp of the last written
///   frame, not the retimed output timestamp, otherwise the gap subtraction
///   mixes two different clock domains and the offset explodes.
/// * Both audio sources subtract the same offset to stay in sync with video.
///
/// Only this type talks to `SCStream`; `ScreenCapture` remains the single place
/// that maps AppKit screens to ScreenCaptureKit displays and one-shot pixels.
@MainActor
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    private enum AudioSource: CaseIterable {
        case system, microphone

        var title: String { self == .system ? "系统声音" : "麦克风" }
        var channels: Int { self == .system ? 2 : 1 }
        var bitrate: Int { self == .system ? 192_000 : 96_000 }
    }

    private struct AudioTrack {
        let input: AVAssetWriterInput
        var lastEnd: CMTime = .zero
        var buffersWritten = 0
    }

    /// Writer state touched from the stream queue. The queue is serial, so all
    /// mutations are ordered; main-actor reads go through `queue.sync`.
    private final class WriterBox: @unchecked Sendable {
        var writer: AVAssetWriter?
        var videoInput: AVAssetWriterInput?
        var audioTracks: [AudioSource: AudioTrack] = [:]
        var frameRate = 30
        var accepting = true
        var isPaused = false
        var sessionStarted = false
        var baseSource: CMTime?
        var lastVideoSource: CMTime?
        var lastVideoOutput: CMTime?
        var pausedOffset: CMTime = .zero
        /// Source timestamp of the last frame written before pausing.
        var pauseSource: CMTime?
        var framesIn = 0
        var framesOut = 0
        var framesDropped = 0
    }

    private let box = WriterBox()
    private let queue = DispatchQueue(label: "com.hexyans.unseen.recorder")
    private var stream: SCStream?
    private var outputURL: URL?
    private var machine = RecordingStateMachine()
    private var activityToken: NSObjectProtocol?

    private(set) var configuration = RecordingConfiguration()
    /// Encoded pixels. Full-screen captures use points × backing scale, i.e.
    /// the same pixel convention as the screenshot pipeline.
    private(set) var pixelSize: CGSize = .zero
    private(set) var microphoneActive = false
    private(set) var systemAudioActive = false
    /// Non-fatal note, e.g. "mic requested but macOS < 15".
    private(set) var warning: String?
    /// Set when ScreenCaptureKit stops the stream unexpectedly.
    private(set) var streamError: String?

    /// Called on every state transition.
    @ObservationIgnored var onStateChange: ((RecordingState) -> Void)?

    var state: RecordingState { machine.state }
    var isActive: Bool { machine.state.isActive }
    /// Last finished session's active duration (excludes pauses).
    var lastElapsed: TimeInterval { machine.lastElapsed }
    var framesWritten: Int { queue.sync { box.framesOut } }

    // MARK: - Lifecycle

    /// Start capturing one screen (full screen, or `region` in global AppKit
    /// points). Returns the URL the writer will finalize on `stop()`.
    @discardableResult
    func start(
        screen: NSScreen,
        region: CGRect? = nil,
        configuration: RecordingConfiguration,
        directory: URL,
        date: Date = Date()
    ) async throws -> URL {
        try Task.checkCancellation()
        guard !state.isActive else { throw RecordingError.alreadyRecording }
        guard ScreenCapture.hasScreenRecordingPermission else {
            throw RecordingError.screenRecordingDenied
        }

        // The camera picture-in-picture is a window owned by this process, but
        // it is *content* for a recording (not chrome like the HUD), so it is
        // deliberately kept out of the own-window exclusion list.
        let (display, ownWindows) = try await ScreenCapture.displayAndOwnWindows(
            matching: screen,
            keepingWindowNumbers: CameraOverlayRegistry.activeWindowNumbers
        )
        try Task.checkCancellation()
        let scale = max(screen.backingScaleFactor, 1)
        let localRect = Self.localTopLeftRect(region: region, on: screen)
        let pointSize = localRect?.size ?? screen.frame.size
        let pixelSize = CGSize(
            width: max(2, (pointSize.width * scale).rounded()),
            height: max(2, (pointSize.height * scale).rounded())
        )
        guard pointSize.width >= 2, pointSize.height >= 2 else { throw RecordingError.noDisplay }

        // Microphone is opt-in and macOS 15+ on the ScreenCaptureKit side.
        var microphone = configuration.capturesMicrophone
        var microphoneDeviceID: String?
        var warnings: [String] = []
        if microphone {
            if #available(macOS 15.0, *) {
                microphone = await Self.authorizeMicrophone()
                if !microphone {
                    warnings.append("麦克风未授权，本次未录制麦克风。")
                } else if let device = AVCaptureDevice.default(for: .audio) {
                    microphoneDeviceID = device.uniqueID
                } else {
                    microphone = false
                    warnings.append("未找到系统默认麦克风，本次未录制麦克风。")
                }
            } else {
                microphone = false
                warnings.append("麦克风录制需要 macOS 15 或更新版本。")
            }
        }
        try Task.checkCancellation()

        let url = RecordingNaming.url(in: directory, date: date, format: configuration.format)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: configuration.format.avFileType)
        } catch {
            throw RecordingError.writerUnavailable(error.localizedDescription)
        }

        let frameRate = configuration.effectiveFrameRate
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(pixelSize.width),
            AVVideoHeightKey: Int(pixelSize.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: configuration.effectiveBitrate,
                AVVideoMaxKeyFrameIntervalKey: max(1, frameRate * 2),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: frameRate
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else {
            throw RecordingError.writerUnavailable("无法创建 H.264 视频轨")
        }
        writer.add(videoInput)

        let requestedAudio = AudioSource.allCases.filter {
            $0 == .system ? configuration.capturesSystemAudio : microphone
        }
        var audioTracks: [AudioSource: AudioTrack] = [:]
        for source in requestedAudio {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: source.channels,
                AVSampleRateKey: 48_000,
                AVEncoderBitRateKey: source.bitrate
            ]
            guard writer.canApply(outputSettings: audioSettings, forMediaType: .audio) else {
                warnings.append("无法编码\(source.title)，本次未录入该声音。")
                continue
            }
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                audioTracks[source] = AudioTrack(input: input)
            } else {
                warnings.append("无法创建\(source.title)音轨，本次未录入该声音。")
            }
        }

        guard writer.startWriting() else {
            writer.cancelWriting()
            throw RecordingError.writerUnavailable(
                writer.error?.localizedDescription ?? "AVAssetWriter.startWriting 失败"
            )
        }

        let systemAudio = audioTracks[.system] != nil
        microphone = audioTracks[.microphone] != nil
        let streamConfiguration = Self.streamConfiguration(
            systemAudio: systemAudio, microphone: microphone, microphoneDeviceID: microphoneDeviceID
        )
        streamConfiguration.width = Int(pixelSize.width)
        streamConfiguration.height = Int(pixelSize.height)
        streamConfiguration.minimumFrameInterval = CMTime(
            value: 1,
            timescale: CMTimeScale(frameRate)
        )
        streamConfiguration.queueDepth = 6
        streamConfiguration.showsCursor = true
        streamConfiguration.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfiguration.captureResolution = .best
        // Fill the requested buffer with exactly the selected rectangle.
        streamConfiguration.scalesToFit = true
        if let localRect {
            streamConfiguration.sourceRect = localRect
        }

        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        let stream = SCStream(filter: filter, configuration: streamConfiguration, delegate: self)

        queue.sync {
            box.writer = writer
            box.videoInput = videoInput
            box.audioTracks = audioTracks
            box.frameRate = frameRate
            box.accepting = true
            box.isPaused = false
            box.sessionStarted = false
            box.baseSource = nil
            box.lastVideoSource = nil
            box.lastVideoOutput = nil
            box.pausedOffset = .zero
            box.pauseSource = nil
            box.framesIn = 0
            box.framesOut = 0
            box.framesDropped = 0
        }

        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if systemAudio {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            }
            if microphone, #available(macOS 15.0, *) {
                try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
            }
            try await stream.startCapture()
        } catch {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            queue.sync {
                box.writer = nil
                box.videoInput = nil
                box.audioTracks.removeAll()
                box.accepting = false
            }
            try Task.checkCancellation()
            throw RecordingError.writerUnavailable(error.localizedDescription)
        }

        self.stream = stream
        self.outputURL = url
        self.pixelSize = pixelSize
        self.microphoneActive = microphone
        self.systemAudioActive = systemAudio
        self.warning = warnings.isEmpty ? nil : warnings.joined(separator: " ")
        self.configuration = configuration
        self.streamError = nil
        machine.reset()
        _ = machine.start(at: Date().timeIntervalSinceReferenceDate)
        beginActivity()
        onStateChange?(state)

        DebugLog.log(
            "recorder: started \(url.lastPathComponent) "
            + "points=\(pointSize) pixels=\(pixelSize) fps=\(frameRate) "
            + "bitrate=\(configuration.effectiveBitrate) systemAudio=\(systemAudioActive) mic=\(microphoneActive)"
        )

        // Waiting for the first frame means an immediate stop still produces a
        // valid file instead of a zero-sample writer.
        let firstFrame = await waitForFirstFrame(timeout: 1.5)
        guard firstFrame, !Task.isCancelled else {
            try await discardSession()
            try Task.checkCancellation()
            throw RecordingError.noFramesCaptured
        }
        return url
    }

    /// Freeze the timeline and stop accepting frames. Returns `false` when the
    /// session is not running (repeated pause is a no-op).
    @discardableResult
    func pause() -> Bool {
        guard machine.state == .recording else { return false }
        let now = Date().timeIntervalSinceReferenceDate
        guard machine.pause(at: now) else { return false }
        queue.sync {
            box.isPaused = true
            box.pauseSource = box.lastVideoSource
        }
        onStateChange?(state)
        DebugLog.log("recorder: paused at \(String(format: "%.2f", machine.elapsed(at: now)))s")
        return true
    }

    /// Resume writing. The first frame after this call absorbs the gap, so the
    /// paused wall-clock time never lands in the file's timeline.
    @discardableResult
    func resume() -> Bool {
        guard machine.state == .paused else { return false }
        let now = Date().timeIntervalSinceReferenceDate
        guard machine.resume(at: now) else { return false }
        queue.sync { box.isPaused = false }
        onStateChange?(state)
        DebugLog.log("recorder: resumed, elapsed \(String(format: "%.2f", machine.elapsed(at: now)))s")
        return true
    }

    /// Stop the stream, finalize the file and report what was written.
    func stop(date: Date = Date()) async throws -> RecordingResult {
        guard state.isActive else { throw RecordingError.notRecording }
        guard machine.stop(at: date.timeIntervalSinceReferenceDate) else {
            throw RecordingError.notRecording
        }
        let elapsed = machine.lastElapsed
        queue.sync {
            box.accepting = false
            box.isPaused = true
        }

        if let stream {
            self.stream = nil
            try? await stream.stopCapture()
        }
        endActivity()

        let (writer, videoInput, audioTracks) = queue.sync {
            let inputs = (box.writer, box.videoInput, box.audioTracks)
            box.writer = nil
            box.videoInput = nil
            box.audioTracks.removeAll()
            return inputs
        }
        videoInput?.markAsFinished()
        for track in audioTracks.values { track.input.markAsFinished() }

        let counters = queue.sync {
            (written: box.framesOut, dropped: box.framesDropped, seen: box.framesIn)
        }
        let url = outputURL
        outputURL = nil
        let format = configuration.format
        var warnings = warning.map { [$0] } ?? []

        guard let writer, let url else {
            throw RecordingError.writerUnavailable("录像写入器已释放")
        }

        await writer.finishWriting()
        let status = writer.status
        DebugLog.log(
            "recorder: finish status=\(status.rawValue) frames=\(counters.written)/\(counters.seen) "
            + "dropped=\(counters.dropped) error=\(writer.error?.localizedDescription ?? "none")"
        )

        onStateChange?(state)

        guard status == .completed else {
            try? FileManager.default.removeItem(at: url)
            throw RecordingError.encoderFailed(
                writer.error?.localizedDescription ?? "AVAssetWriter 状态 \(status.rawValue)"
            )
        }
        guard counters.written > 0 else {
            try? FileManager.default.removeItem(at: url)
            throw RecordingError.noFramesCaptured
        }

        let recorded = audioTracks.filter { $0.value.buffersWritten > 0 }
        for source in AudioSource.allCases where audioTracks[source] != nil && recorded[source] == nil {
            warnings.append("没有收到\(source.title)的音频数据。")
        }
        if recorded.count > 1 {
            do {
                try await RecordingAudioMix.combineTracks(in: url, format: format)
            } catch {
                DebugLog.log("recorder: audio mix failed: \(error.localizedDescription)")
                warnings.append("音频混合失败，已将系统声音和麦克风保留为两条音轨。")
            }
        }

        return RecordingResult(
            url: url,
            elapsed: elapsed,
            pixelSize: pixelSize,
            framesWritten: counters.written,
            framesDropped: counters.dropped,
            microphone: recorded[.microphone] != nil,
            systemAudio: recorded[.system] != nil,
            audioWarning: warnings.isEmpty ? nil : warnings.joined(separator: " ")
        )
    }

    /// Abandon a session: stop the stream, cancel the writer and delete the
    /// partial file. Safe to call when idle.
    func cancel() async throws {
        guard state.isActive else { return }
        try await discardSession()
        DebugLog.log("recorder: cancelled")
    }

    // MARK: - Clock

    func elapsed(at date: Date = Date()) -> TimeInterval {
        machine.elapsed(at: date.timeIntervalSinceReferenceDate)
    }

    func elapsedText(at date: Date = Date()) -> String {
        Self.elapsedText(elapsed(at: date))
    }

    /// `MM:SS`, or `H:MM:SS` past an hour.
    static func elapsedText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    // MARK: - Stream output

    nonisolated func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            guard Self.isCompleteFrame(sampleBuffer) else { return }
            Self.appendVideo(sampleBuffer, box: box)
        case .audio:
            Self.appendAudio(sampleBuffer, from: .system, box: box)
        case .microphone:
            if #available(macOS 15.0, *) {
                Self.appendAudio(sampleBuffer, from: .microphone, box: box)
            }
        @unknown default:
            break
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let message = error.localizedDescription
        DebugLog.log("recorder: stream stopped with error: \(message)")
        Task { @MainActor [weak self] in
            self?.streamError = message
        }
    }

    /// ScreenCaptureKit also emits idle/blank frames; only `.complete` carries
    /// real pixels.
    nonisolated private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ) as? [[SCStreamFrameInfo: Any]],
        let raw = attachments.first?[.status] as? Int,
        let status = SCFrameStatus(rawValue: raw) else {
            return true
        }
        return status == .complete
    }

    nonisolated private static func appendVideo(_ sampleBuffer: CMSampleBuffer, box: WriterBox) {
        box.framesIn += 1
        guard box.accepting,
              let input = box.videoInput,
              let writer = box.writer,
              writer.status == .writing else { return }
        if box.isPaused {
            box.framesDropped += 1
            return
        }
        let source = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard source.isValid else { return }

        if !box.sessionStarted {
            writer.startSession(atSourceTime: .zero)
            box.sessionStarted = true
            box.baseSource = source
        }
        guard let base = box.baseSource else { return }

        // First frame after a resume: absorb the whole paused gap so the
        // output timeline continues where it stopped.
        if let pauseSource = box.pauseSource {
            let gap = CMTimeSubtract(source, pauseSource)
            if gap.isValid, CMTimeCompare(gap, .zero) > 0 {
                box.pausedOffset = CMTimeAdd(box.pausedOffset, gap)
            }
            box.pauseSource = nil
        }
        box.lastVideoSource = source

        var output = CMTimeSubtract(CMTimeSubtract(source, base), box.pausedOffset)
        if !output.isValid || output.seconds < 0 { output = .zero }
        if let last = box.lastVideoOutput, CMTimeCompare(output, last) <= 0 {
            output = CMTimeAdd(
                last,
                CMTime(value: 1, timescale: CMTimeScale(max(600, box.frameRate * 2)))
            )
        }
        guard input.isReadyForMoreMediaData,
              let retimed = retimed(sampleBuffer, to: output),
              input.append(retimed) else { return }
        box.lastVideoOutput = output
        box.framesOut += 1
    }

    nonisolated private static func appendAudio(
        _ sampleBuffer: CMSampleBuffer, from audioSource: AudioSource, box: WriterBox
    ) {
        guard box.accepting,
              !box.isPaused, box.pauseSource == nil,
              var track = box.audioTracks[audioSource], box.writer?.status == .writing else { return }
        // Audio may arrive before the first video frame; the writer session
        // only exists after that frame.
        guard let base = box.baseSource else { return }
        let source = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard source.isValid else { return }

        var output = CMTimeSubtract(CMTimeSubtract(source, base), box.pausedOffset)
        guard output.isNumeric, output >= .zero else { return }
        if output < track.lastEnd {
            // A tiny clock conversion rounding error is safe to snap. Drop
            // larger overlaps, such as buffers queued around a pause boundary.
            guard track.lastEnd - output <= CMTime(value: 1, timescale: 48_000) else { return }
            output = track.lastEnd
        }
        guard track.input.isReadyForMoreMediaData,
              let retimed = retimed(sampleBuffer, to: output),
              track.input.append(retimed) else { return }
        let duration = CMSampleBufferGetDuration(sampleBuffer)
        track.lastEnd = duration.isNumeric && duration > .zero
            ? output + duration : output + CMTime(value: 1, timescale: 48_000)
        track.buffersWritten += 1
        box.audioTracks[audioSource] = track
    }

    /// Copy one sample buffer with all timing shifted onto `pts`.
    nonisolated private static func retimed(
        _ sampleBuffer: CMSampleBuffer,
        to pts: CMTime
    ) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer,
            entryCount: 0,
            arrayToFill: nil,
            entriesNeededOut: &count
        ) == noErr, count > 0 else { return sampleBuffer }

        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer,
            entryCount: count,
            arrayToFill: &timing,
            entriesNeededOut: nil
        ) == noErr else { return sampleBuffer }

        let delta = CMTimeSubtract(pts, timing[0].presentationTimeStamp)
        for index in 0..<count {
            timing[index].decodeTimeStamp = .invalid
            timing[index].presentationTimeStamp = CMTimeAdd(
                timing[index].presentationTimeStamp,
                delta
            )
        }

        var output: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: count,
            sampleTimingArray: &timing,
            sampleBufferOut: &output
        ) == noErr else { return nil }
        return output
    }

    // MARK: - Helpers

    private static func authorizeMicrophone() async -> Bool {
        // TCC terminates the process if a development or modified app bundle
        // reaches requestAccess without this metadata.
        guard let usage = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String,
              !usage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    static func streamConfiguration(
        systemAudio: Bool, microphone: Bool, microphoneDeviceID: String? = nil
    ) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = systemAudio
        if systemAudio {
            configuration.sampleRate = 48_000
            configuration.channelCount = 2
            configuration.excludesCurrentProcessAudio = true
        }
        if #available(macOS 15.0, *) {
            configuration.captureMicrophone = microphone
            if microphone { configuration.microphoneCaptureDeviceID = microphoneDeviceID }
        }
        return configuration
    }

    /// AppKit region (global, bottom-left) → ScreenCaptureKit `sourceRect`
    /// (display-local, top-left), clipped to the screen.
    static func localTopLeftRect(region: CGRect?, on screen: NSScreen) -> CGRect? {
        localTopLeftRect(region: region, screenFrame: screen.frame)
    }

    /// Pure version used by the self test: same conversion without needing an
    /// `NSScreen`.
    static func localTopLeftRect(region: CGRect?, screenFrame: CGRect) -> CGRect? {
        guard let region else { return nil }
        let clipped = region.intersection(screenFrame)
        guard !clipped.isNull, clipped.width >= 2, clipped.height >= 2 else { return nil }
        return CGRect(
            x: clipped.minX - screenFrame.minX,
            y: screenFrame.maxY - clipped.maxY,
            width: clipped.width,
            height: clipped.height
        )
    }

    private func waitForFirstFrame(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !Task.isCancelled, Date() < deadline {
            if queue.sync(execute: { box.framesIn > 0 }) { return true }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
        return queue.sync { box.framesIn > 0 }
    }

    /// Stop delivery before releasing the inputs and deleting the partial file.
    private func discardSession() async throws {
        machine.reset()
        defer {
            endActivity()
            onStateChange?(state)
        }
        queue.sync {
            box.accepting = false
            box.isPaused = true
        }
        if let stream {
            self.stream = nil
            try? await stream.stopCapture()
        }
        let writer = box.writer
        let url = outputURL
        outputURL = nil
        queue.sync {
            box.writer = nil
            box.videoInput = nil
            box.audioTracks.removeAll()
        }
        if let writer, writer.status == .writing { writer.cancelWriting() }
        if let url {
            do { try FileManager.default.removeItem(at: url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile {}
        }
    }

    private func beginActivity() {
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "正在录制屏幕"
        )
    }

    private func endActivity() {
        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken)
            self.activityToken = nil
        }
    }
}
