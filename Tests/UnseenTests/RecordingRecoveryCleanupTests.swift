import Foundation
import Testing
@testable import Unseen

@MainActor
struct RecordingRecoveryCleanupTests {
    private let files = FileManager.default

    private func fixture(_ root: URL) throws -> (file: RecordingFile, entry: URL) {
        let folder = root.appendingPathComponent("volume")
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = RecordingFile(directory: folder, date: Date(timeIntervalSinceNow: -7200), format: .mp4)
        let registry = root.appendingPathComponent("registry")
        let lease = try RecordingRecovery.register(file, in: registry)
        try Data([1, 2]).write(to: file.workingURL)
        try files.setAttributes([.modificationDate: file.date], ofItemAtPath: file.workingURL.path)
        try Data([3]).write(to: file.audioURL(for: .system))
        return (file, lease.directory)
    }

    @Test func nonPlayableAndUnregisteredFilesAreNeverSwept() async throws {
        let root = try makeTestDirectory()
        defer { try? files.removeItem(at: root) }
        let (file, entry) = try fixture(root)
        let orphan = RecordingFile(directory: file.directory, date: file.date, format: .mov)
        try Data([4]).write(to: orphan.workingURL)
        _ = await RecordingRecovery.cleanExpired(in: entry.deletingLastPathComponent())
        #expect(try Data(contentsOf: file.workingURL) == Data([1, 2]))
        #expect(try Data(contentsOf: file.audioURL(for: .system)) == Data([3]))
        #expect(try Data(contentsOf: orphan.workingURL) == Data([4]))
        #expect(files.fileExists(atPath: entry.path))
    }

    @Test func aChangedMovieOrNewCancellationPreventsDeletion() throws {
        let root = try makeTestDirectory()
        defer { try? files.removeItem(at: root) }
        let (file, entry) = try fixture(root)
        let snapshot = try #require(try RecordingRecoveryFiles(file, entry: entry))
        try Data([9]).write(to: file.workingURL, options: .atomic)
        try snapshot.removeIfUnchanged()
        #expect(try Data(contentsOf: file.workingURL) == Data([9]))
        #expect(try Data(contentsOf: file.audioURL(for: .system)) == Data([3]))
        let cancelled = try #require(try RecordingRecoveryFiles(file, entry: entry))
        try RecordingRecovery.Lease(directory: entry).markDiscarded()
        try cancelled.removeIfUnchanged()
        #expect(try Data(contentsOf: file.workingURL) == Data([9]))
        #expect(files.fileExists(atPath: entry.path))
    }

    @Test func directoryOrLinkInPlaceOfAnAudioTrackProtectsTheWholeGroup() throws {
        let root = try makeTestDirectory()
        defer { try? files.removeItem(at: root) }
        let (file, entry) = try fixture(root)
        let mic = file.audioURL(for: .microphone)
        let saved = file.suggestedURL
        try Data([5]).write(to: saved)
        try files.createSymbolicLink(at: mic, withDestinationURL: saved)
        #expect(throws: POSIXError.self) { try RecordingRecoveryFiles(file, entry: entry) }
        try files.removeItem(at: mic)
        try files.createDirectory(at: mic, withIntermediateDirectories: false)
        let unrelated = mic.appendingPathComponent("keep")
        try Data([6]).write(to: unrelated)
        #expect(throws: POSIXError.self) { try RecordingRecoveryFiles(file, entry: entry) }
        #expect(try Data(contentsOf: unrelated) == Data([6]))
        #expect(try Data(contentsOf: saved) == Data([5]))
        #expect(try Data(contentsOf: file.workingURL) == Data([1, 2]))
        #expect(try Data(contentsOf: file.audioURL(for: .system)) == Data([3]))
    }

    @Test func movingTheVolumeDuringInspectionCancelsTheWholeRemoval() throws {
        let root = try makeTestDirectory()
        defer { try? files.removeItem(at: root) }
        let (file, entry) = try fixture(root)
        let snapshot = try #require(try RecordingRecoveryFiles(file, entry: entry))
        let moved = root.appendingPathComponent("moved")
        try files.moveItem(at: file.directory, to: moved)
        try files.createDirectory(at: file.directory, withIntermediateDirectories: false)
        try Data([5]).write(to: file.workingURL)
        try snapshot.removeIfUnchanged()
        #expect(files.fileExists(atPath: moved.appendingPathComponent(file.workingURL.lastPathComponent).path))
        #expect(try Data(contentsOf: file.workingURL) == Data([5]))
        #expect(files.fileExists(atPath: entry.appendingPathComponent("record.json").path))
    }

    @Test func ignoresMismatchedIdentitiesAndLinkedReceipts() throws {
        let root = try makeTestDirectory()
        defer { try? files.removeItem(at: root) }
        let (file, entry) = try fixture(root)
        let other = RecordingFile(directory: file.directory, date: file.date, format: file.format)
        #expect(try RecordingRecoveryFiles(other, entry: entry) == nil)
        let record = entry.appendingPathComponent("record.json")
        let elsewhere = root.appendingPathComponent("other.json")
        try files.moveItem(at: record, to: elsewhere)
        try files.createSymbolicLink(at: record, withDestinationURL: elsewhere)
        #expect(!RecordingRecoveryFiles.isRegistration(entry))
        #expect(files.fileExists(atPath: file.workingURL.path))
    }
}
