import AVFoundation
import Darwin
import Foundation

/// Keeps a small catalogue in Application Support. The media stays on the
/// user's chosen volume, where it can be published with a single rename.
@MainActor
enum RecordingRecovery {
    struct Candidate {
        let file: RecordingFile
        let duration: TimeInterval
        let expiresAt: Date
        // Reserve the clip from presentation of the recovery picker through export.
        fileprivate let lease: Lease
    }

    struct Result {
        let url: URL
        let warnings: [String]
    }

    final class Lease {
        let directory: URL
        private let descriptor: Int32

        init(directory: URL, create: Bool = false) throws {
            self.directory = directory
            let path = directory.appendingPathComponent("lease").path
            let flags = O_RDWR | O_CLOEXEC | O_NOFOLLOW | (create ? O_CREAT : 0)
            let fd = open(path, flags, mode_t(0o600))
            guard fd >= 0 else { throw RecordingRecovery.systemError() }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                let error = RecordingRecovery.systemError()
                close(fd)
                throw error
            }
            descriptor = fd
        }

        deinit { close(descriptor) }

        var discarded: Bool {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent("discarded").path)
        }

        func markDiscarded() throws {
            try Data().write(to: directory.appendingPathComponent("discarded"), options: .atomic)
        }

        private var failureMarker: URL { directory.appendingPathComponent("failed") }

        func markFailed() {
            // Even a long-paused clip gets a full hour from the save error.
            try? Data().write(to: failureMarker, options: .atomic)
        }

        func recoveryWindow(for file: RecordingFile) -> Range<Date>? {
            func modified(_ url: URL) -> Date? {
                try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }
            // A crash, an older registration or a full disk may leave no marker.
            guard let failedAt = modified(failureMarker) ?? modified(file.workingURL) else { return nil }
            return failedAt..<failedAt.addingTimeInterval(60 * 60)
        }

        func recoveryDeadline(for file: RecordingFile, at now: Date = Date()) -> Date? {
            guard let window = recoveryWindow(for: file), window.contains(now) else { return nil }
            return window.upperBound
        }

        func clear() {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    static func prepareWriter(_ writer: AVAssetWriter) {
        // A short first fragment protects small clips. Subsequent fragments
        // have less overhead on external drives at a ten-second interval.
        writer.initialMovieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        writer.movieFragmentInterval = CMTime(seconds: 10, preferredTimescale: 600)
    }

    static func register(_ file: RecordingFile, in root: URL? = nil) throws -> Lease {
        let registry = root ?? storage
        let directory = entryDirectory(for: file, in: registry)
        try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // Own this entry exclusively before attempting any cleanup. An existing
        // lease or a record left by an interrupted session must survive a retry.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        do {
            let lease = try Lease(directory: directory, create: true)
            try JSONEncoder().encode(file).write(to: directory.appendingPathComponent("record.json"), options: .atomic)
            return lease
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private static func registeredFile(in directory: URL) -> RecordingFile? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("record.json")),
              let file = try? JSONDecoder().decode(RecordingFile.self, from: data),
              file.id.uuidString == directory.lastPathComponent, file.directory.isFileURL else { return nil }
        return file
    }

    // Release the lease before awaiting media inspection so opening a menu
    // cannot lock out a recovery started from that same menu.
    private static func previewFile(in directory: URL) -> (file: RecordingFile, expiresAt: Date)? {
        guard let lease = try? Lease(directory: directory), !lease.discarded,
              let file = registeredFile(in: directory),
              let deadline = lease.recoveryDeadline(for: file) else { return nil }
        return (file, deadline)
    }

    static func menuDeadline(in root: URL? = nil) async -> Date? {
        let entries = (try? FileManager.default.contentsOfDirectory(at: root ?? storage, includingPropertiesForKeys: nil)) ?? []
        var latest: Date?
        for directory in entries {
            if Task.isCancelled { return nil }
            guard let preview = previewFile(in: directory),
                  preview.expiresAt > (latest ?? .distantPast),
                  (try? await playableDuration(of: AVURLAsset(url: preview.file.workingURL))) != nil else { continue }
            latest = preview.expiresAt
        }
        guard let latest, latest > Date() else { return nil }
        return latest
    }

    /// The menus stay visible until the last playable clip expires. Cleanup
    /// must wake for the first deadline, including when no menu is opened.
    static func cleanExpired(in root: URL? = nil, now: () -> Date = Date.init) async -> Date? {
        let registry = root ?? storage
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: registry, includingPropertiesForKeys: nil
        ) else { return nil }
        var next: Date?
        func schedule(_ date: Date) { next = min(next ?? date, date) }

        for directory in entries {
            do {
                guard UUID(uuidString: directory.lastPathComponent) != nil,
                      RecordingRecoveryFiles.isRegistration(directory) else { continue }
                let lease = try Lease(directory: directory)
                defer { withExtendedLifetime(lease) {} }
                guard !lease.discarded, let file = registeredFile(in: directory),
                      let window = lease.recoveryWindow(for: file) else { continue }
                guard window.upperBound <= now() else {
                    schedule(window.upperBound)
                    continue
                }
                guard let files = try RecordingRecoveryFiles(file, entry: directory),
                      (try? await playableDuration(of: AVURLAsset(url: file.workingURL))) != nil,
                      !Task.isCancelled, !lease.discarded,
                      lease.recoveryWindow(for: file) == window,
                      window.upperBound <= now() else { continue }
                try files.removeIfUnchanged()
            } catch {
                // Another process may own the lease, or the disk may be
                // temporarily read-only. Leave the registration for retry.
                schedule(now().addingTimeInterval(5 * 60))
            }
        }
        return next
    }

    // A cancelled recording never makes the recovery menu visible. Retry
    // interrupted discards independently when storage becomes available.
    static func retryDiscarded(in root: URL? = nil) {
        let entries = (try? FileManager.default.contentsOfDirectory(at: root ?? storage, includingPropertiesForKeys: nil)) ?? []
        for directory in entries {
            guard let lease = try? Lease(directory: directory), lease.discarded,
                  let file = registeredFile(in: directory) else { continue }
            cleanDiscarded(file, lease: lease)
        }
    }

    private static func cleanDiscarded(_ file: RecordingFile, lease: Lease) {
        guard FileManager.default.fileExists(atPath: file.directory.path),
              (try? removeWorkingFiles(for: file)) != nil else { return }
        lease.clear()
    }

    static func pending(in root: URL? = nil) async -> [Candidate] {
        let files = FileManager.default
        let entries = (try? files.contentsOfDirectory(at: root ?? storage, includingPropertiesForKeys: nil)) ?? []
        var results: [Candidate] = []
        for directory in entries {
            guard let lease = try? Lease(directory: directory),
                  let file = registeredFile(in: directory) else { continue }
            defer { withExtendedLifetime(lease) {} }
            if lease.discarded {
                cleanDiscarded(file, lease: lease)
                continue
            }
            guard let deadline = lease.recoveryDeadline(for: file),
                  files.fileExists(atPath: file.workingURL.path),
                  let duration = try? await playableDuration(of: AVURLAsset(url: file.workingURL)) else { continue }
            results.append(Candidate(file: file, duration: duration, expiresAt: deadline, lease: lease))
        }
        let now = Date()
        return results.filter { $0.expiresAt > now }.sorted { $0.file.date > $1.file.date }
    }

    static func recover(_ candidate: Candidate) async throws -> Result {
        let lease = candidate.lease
        guard !lease.discarded else { throw RecordingError.noFramesCaptured }
        let result = try await finalize(candidate.file, remuxVideo: true)
        lease.clear()
        return result
    }

    static func finalize(_ file: RecordingFile, remuxVideo: Bool) async throws -> Result {
        let files = FileManager.default
        let sidecars = RecordingAudioSource.allCases.map { ($0, file.audioURL(for: $0)) }.filter {
            files.fileExists(atPath: $0.1.path)
        }
        if sidecars.isEmpty, !remuxVideo { return Result(url: try file.publish(), warnings: []) }

        let asset = AVURLAsset(url: file.workingURL)
        _ = try await playableDuration(of: asset)
        let input: AVAsset
        var warnings: [String] = []
        let existingAudio = try await asset.loadTracks(withMediaType: .audio)
        if sidecars.isEmpty || !existingAudio.isEmpty {
            // If a previous recovery already consolidated the working movie,
            // don't add the same sidecars to it a second time.
            input = asset
        } else {
            guard let video = try await asset.loadTracks(withMediaType: .video).first else {
                throw RecordingError.noFramesCaptured
            }
            let composition = AVMutableComposition()
            let videoRange = try await video.load(.timeRange)
            guard let target = composition.addMutableTrack(withMediaType: .video,
                                                            preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw RecordingError.noFramesCaptured
            }
            try target.insertTimeRange(videoRange, of: video, at: videoRange.start)
            target.preferredTransform = try await video.load(.preferredTransform)
            let recordingRange = CMTimeRange(start: .zero, duration: videoRange.end)
            for (source, url) in sidecars {
                let audio = AVURLAsset(url: url)
                do {
                    guard let track = try await audio.loadTracks(withMediaType: .audio).first else {
                        throw RecordingError.noFramesCaptured
                    }
                    let range = try await track.load(.timeRange).intersection(recordingRange)
                    guard range.duration.isNumeric, range.duration > .zero,
                          let target = composition.addMutableTrack(withMediaType: .audio,
                                                                   preferredTrackID: kCMPersistentTrackID_Invalid) else {
                        throw RecordingError.noFramesCaptured
                    }
                    do { try target.insertTimeRange(range, of: track, at: range.start) }
                    catch { composition.removeTrack(target); throw error }
                } catch {
                    warnings.append("\(source.title)的音轨无法读取。")
                    DebugLog.log("recording: invalid audio sidecar: \(error.localizedDescription)")
                }
            }
            input = composition
        }

        let temporary = file.directory.appendingPathComponent(
            RecordingFile.temporaryPrefix + file.id.uuidString + "-recover-" + UUID().uuidString,
            isDirectory: true
        )
        try files.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: temporary) }
        let staging = temporary.appendingPathComponent("movie").appendingPathExtension(file.format.fileExtension)
        try await RecordingAudioMix.export(input, preset: AVAssetExportPresetPassthrough,
                                           to: staging, as: file.format.avFileType)
        _ = try await playableDuration(of: AVURLAsset(url: staging))
        do {
            try await RecordingAudioMix.combineTracks(in: staging, format: file.format)
        } catch {
            warnings.append("音频混合失败，原有音轨已分别保留。")
            DebugLog.log("recording recovery: audio mix failed: \(error.localizedDescription)")
        }

        // Keep the original available throughout export. Once staging is
        // complete, atomically replace the working copy before publishing it.
        // A second interruption can then resume recovery from that copy.
        let renamed = staging.withUnsafeFileSystemRepresentation { source in
            file.workingURL.withUnsafeFileSystemRepresentation { rename(source, $0) }
        }
        guard renamed == 0 else { throw systemError() }
        // Audio is now in the working movie, so the sidecars can be cleaned
        // up before exposing the final name. The working movie can still be
        // recovered if the app exits before the following move.
        try? removeMedia(RecordingAudioSource.allCases.map { file.audioURL(for: $0) })
        let destination = try file.publish()
        return Result(url: destination, warnings: warnings)
    }

    static func removeWorkingFiles(for file: RecordingFile) throws {
        let urls = [file.workingURL] + RecordingAudioSource.allCases.map { file.audioURL(for: $0) }
        try removeMedia(urls)
    }

    private static func removeMedia(_ urls: [URL]) throws {
        var lastError: Error?
        for url in urls {
            do { try FileManager.default.removeItem(at: url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {}
            catch { lastError = error }
        }
        if let lastError { throw lastError }
    }

    private static var storage: URL {
        AppModel.resolveStorageDirectory().appendingPathComponent("RecordingRecovery", isDirectory: true)
    }

    private static func entryDirectory(for file: RecordingFile, in root: URL) -> URL {
        root.appendingPathComponent(file.id.uuidString, isDirectory: true)
    }

    private static func playableDuration(of asset: AVURLAsset) async throws -> Double {
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let duration = try await asset.load(.duration).seconds
        guard !tracks.isEmpty, duration.isFinite, duration > 0 else { throw RecordingError.noFramesCaptured }
        return duration
    }

    nonisolated private static func systemError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
}
