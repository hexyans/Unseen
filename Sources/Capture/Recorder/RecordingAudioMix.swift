import AVFoundation
import Foundation

/// Finalizes a recording that contains separate system and microphone tracks.
/// Mix just the audio, then remux it with the original H.264 video.
@MainActor
enum RecordingAudioMix {
    static func combineTracks(in url: URL, format: RecordingFormat) async throws {
        let asset = AVURLAsset(url: url)
        let sources = try await asset.loadTracks(withMediaType: .audio)
        guard sources.count > 1 else { return }
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw RecordingError.noFramesCaptured
        }

        let directory = url.deletingLastPathComponent()
            .appendingPathComponent(".unseen-audio-\(UUID().uuidString)", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }

        let audio = AVMutableComposition()
        let audioMix = AVMutableAudioMix()
        var levels: [AVAudioMixInputParameters] = []
        for source in sources {
            let track = try await add(source, to: audio, as: .audio)
            let level = AVMutableAudioMixInputParameters(track: track)
            level.setVolume(1 / Float(sources.count), at: .zero)
            levels.append(level)
        }
        audioMix.inputParameters = levels
        let mixedURL = directory.appendingPathComponent("audio.m4a")
        try await export(audio, preset: AVAssetExportPresetAppleM4A, to: mixedURL, as: .m4a, mix: audioMix)
        let mixedAsset = AVURLAsset(url: mixedURL)
        guard let mixed = try await mixedAsset.loadTracks(withMediaType: .audio).first else {
            throw RecordingError.encoderFailed("无法读取混合音轨")
        }

        let movie = AVMutableComposition()
        let videoTrack = try await add(video, to: movie, as: .video)
        videoTrack.preferredTransform = try await video.load(.preferredTransform)
        _ = try await add(mixed, to: movie, as: .audio)
        let exportURL = directory.appendingPathComponent(url.lastPathComponent)
        try await export(movie, preset: AVAssetExportPresetPassthrough, to: exportURL, as: format.avFileType)

        // Both files are on the same volume. Keep the original available if
        // audio export, remuxing or replacement fails.
        let renamed = exportURL.withUnsafeFileSystemRepresentation { from in
            url.withUnsafeFileSystemRepresentation { to in
                rename(from, to)
            }
        }
        guard renamed == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }

    private static func add(
        _ source: AVAssetTrack, to composition: AVMutableComposition, as type: AVMediaType
    ) async throws -> AVMutableCompositionTrack {
        let range = try await source.load(.timeRange)
        guard let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw RecordingError.encoderFailed("无法创建混合录像轨道")
        }
        try track.insertTimeRange(range, of: source, at: range.start)
        return track
    }

    private static func export(
        _ asset: AVAsset, preset: String, to url: URL, as type: AVFileType, mix: AVAudioMix? = nil
    ) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw RecordingError.encoderFailed("无法创建音频导出任务")
        }
        session.audioMix = mix
        if #available(macOS 15.0, *) {
            try await session.export(to: url, as: type)
        } else {
            session.outputURL = url
            session.outputFileType = type
            await session.export()
            guard session.status == .completed else {
                throw session.error ?? RecordingError.encoderFailed("无法导出混合音轨")
            }
        }
    }
}
