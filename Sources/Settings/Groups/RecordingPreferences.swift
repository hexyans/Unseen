import Foundation
import Observation

@MainActor
@Observable
final class RecordingPreferences {
    private typealias Key = AppSettings.Key
    private let defaults: UserDefaults

    // MARK: - 录屏

    /// `mp4` or `mov`. Both are H.264; only the container differs.
    var format: String {
        didSet { defaults.set(format, forKey: Key.recordingFormat) }
    }
    var frameRate: Int {
        didSet { defaults.set(frameRate, forKey: Key.recordingFrameRate) }
    }
    /// Bits per second. Free text in the UI, clamped by
    /// `RecordingConfiguration.effectiveBitrate` when used.
    var bitrate: Int {
        didSet { defaults.set(bitrate, forKey: Key.recordingBitrate) }
    }
    var systemAudio: Bool {
        didSet { defaults.set(systemAudio, forKey: Key.recordingSystemAudio) }
    }
    var microphone: Bool {
        didSet { defaults.set(microphone, forKey: Key.recordingMicrophone) }
    }

    var configuration: RecordingConfiguration {
        RecordingConfiguration(
            format: RecordingFormat(rawValue: format) ?? .mp4,
            frameRate: frameRate,
            bitrate: bitrate,
            capturesMicrophone: microphone,
            capturesSystemAudio: systemAudio
        )
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        format = defaults.string(forKey: Key.recordingFormat) ?? "mp4"
        frameRate = defaults.integer(forKey: Key.recordingFrameRate)
        bitrate = defaults.integer(forKey: Key.recordingBitrate)
        systemAudio = defaults.bool(forKey: Key.recordingSystemAudio)
        microphone = defaults.bool(forKey: Key.recordingMicrophone)
    }

    func reload() {
        let stored = RecordingPreferences(defaults: defaults)
        format = stored.format
        frameRate = stored.frameRate
        bitrate = stored.bitrate
        systemAudio = stored.systemAudio
        microphone = stored.microphone
    }
}
