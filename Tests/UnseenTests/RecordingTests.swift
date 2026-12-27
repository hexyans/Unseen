import AppKit
import Foundation
import Testing
@testable import Unseen

struct RecordingTests {
    @Test func pausesAndRestarts() {
        var state = RecordingStateMachine()
        #expect(state.stop(at: 1) == false)
        #expect(state.start(at: 2) == true)
        #expect(state.start(at: 3) == false)
        #expect(state.pause(at: 4) == true)
        #expect(state.elapsed(at: 20) == 2)
        #expect(state.resume(at: 30) == true)
        #expect(state.stop(at: 31) == true)
        #expect(state.lastElapsed == 3)
        #expect(state.elapsed(at: 41) == 3)
        #expect(state.start(at: 60) == true)
        #expect(state.elapsed(at: 61) == 1)
    }

    @Test func stoppingWhilePausedFreezesTheTimelineUntilRestart() {
        var clock = RecordingTimeline()
        #expect(clock.end(at: 1) == 0)
        clock.begin(at: 10)
        #expect(clock.pause(at: 12) == true)
        #expect(clock.end(at: 20) == 2)
        #expect(!clock.isPaused)
        #expect(clock.elapsed(at: 25) == 2)
        #expect(clock.end(at: 30) == 2)
        #expect(clock.pause(at: 35) == false)
        #expect(clock.resume(at: 36) == false)
        clock.begin(at: 40)
        #expect(clock.elapsed(at: 43) == 3)
    }

    @MainActor @Test func duplicateRegistrationPreservesLiveAndRecoverableSessions() throws {
        let folder = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let registry = folder.appendingPathComponent("recovery")
        let file = RecordingFile(directory: folder, date: Date(), format: .mov)
        let entry = registry.appendingPathComponent(file.id.uuidString)
        let record = entry.appendingPathComponent("record.json")
        let bytes: Data
        do {
            let lease = try RecordingRecovery.register(file, in: registry)
            defer { withExtendedLifetime(lease) {} }
            bytes = try Data(contentsOf: record)
            #expect(throws: (any Error).self) { try RecordingRecovery.register(file, in: registry) }
            #expect(try Data(contentsOf: record) == bytes)
            try lease.markDiscarded()
        }
        #expect(throws: (any Error).self) { try RecordingRecovery.register(file, in: registry) }
        let abandoned = try RecordingRecovery.Lease(directory: entry)
        #expect(abandoned.discarded)
        #expect(try Data(contentsOf: record) == bytes)
    }

    @MainActor @Test func recoveryHourSurvivesReopeningAndStartsAtFailure() throws {
        let folder = try makeTestDirectory()
        let files = FileManager.default
        defer { try? files.removeItem(at: folder) }
        let registry = folder.appendingPathComponent("recovery")
        let lastWrite = Date(timeIntervalSince1970: 1_700_000_000)
        let file = RecordingFile(directory: folder, date: lastWrite.addingTimeInterval(-7200), format: .mov)
        let entry = registry.appendingPathComponent(file.id.uuidString)
        let deadline: Date
        do {
            let lease = try RecordingRecovery.register(file, in: registry)
            try Data([1]).write(to: file.workingURL)
            try files.setAttributes([.modificationDate: lastWrite], ofItemAtPath: file.workingURL.path)
            let end = lastWrite.addingTimeInterval(3600)
            #expect(lease.recoveryDeadline(for: file, at: lastWrite.addingTimeInterval(-1)) == nil)
            #expect(lease.recoveryDeadline(for: file, at: lastWrite) == end)
            #expect(lease.recoveryDeadline(for: file, at: end.addingTimeInterval(-1)) == end)
            #expect(lease.recoveryDeadline(for: file, at: end) == nil)

            let before = Date()
            lease.markFailed()
            deadline = try #require(lease.recoveryDeadline(for: file))
            #expect(deadline.timeIntervalSince(before) >= 3599 && deadline.timeIntervalSinceNow <= 3600)
        }
        let reopened = try RecordingRecovery.Lease(directory: entry)
        #expect(reopened.recoveryDeadline(for: file, at: deadline.addingTimeInterval(-1)) == deadline)
        #expect(reopened.recoveryDeadline(for: file, at: deadline) == nil)
        #expect(try Data(contentsOf: file.workingURL) == Data([1]))
    }

    @MainActor @Test func missingOrUnplayableRecordingsHaveNoRecoveryDeadline() async throws {
        let folder = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let registry = folder.appendingPathComponent("recovery")
        let file = RecordingFile(directory: folder, date: Date(), format: .mp4)
        try RecordingRecovery.register(file, in: registry).markFailed()
        #expect(await RecordingRecovery.menuDeadline(in: registry) == nil)
        try Data([1, 2]).write(to: file.workingURL)
        #expect(await RecordingRecovery.menuDeadline(in: registry) == nil)
        #expect(await RecordingRecovery.pending(in: registry).isEmpty)
    }

    @MainActor @Test func discardedRecordingRetriesWhenStorageReturns() async throws {
        let folder = try makeTestDirectory()
        let files = FileManager.default
        defer { try? files.removeItem(at: folder) }
        let registry = folder.appendingPathComponent("recovery")
        let volume = folder.appendingPathComponent("volume")
        let detached = folder.appendingPathComponent("detached")
        try files.createDirectory(at: volume, withIntermediateDirectories: true)
        let file = RecordingFile(directory: volume, date: Date(), format: .mov)
        let entry = registry.appendingPathComponent(file.id.uuidString)
        let media = [file.workingURL] + RecordingAudioSource.allCases.map { file.audioURL(for: $0) }
        let published = file.suggestedURL
        do {
            let lease = try RecordingRecovery.register(file, in: registry)
            for url in media { try Data([1]).write(to: url) }
            try Data([2]).write(to: published)
            try lease.markDiscarded()
            RecordingRecovery.retryDiscarded(in: registry)
            withExtendedLifetime(lease) {}
            #expect(files.fileExists(atPath: entry.path))
        }
        #expect(await RecordingRecovery.menuDeadline(in: registry) == nil)
        #expect(media.allSatisfy { files.fileExists(atPath: $0.path) })
        try files.moveItem(at: volume, to: detached)
        RecordingRecovery.retryDiscarded(in: registry)
        #expect(files.fileExists(atPath: entry.path))
        try files.moveItem(at: detached, to: volume)
        RecordingRecovery.retryDiscarded(in: registry)
        #expect(!files.fileExists(atPath: entry.path))
        #expect(media.allSatisfy { !files.fileExists(atPath: $0.path) })
        #expect(try Data(contentsOf: published) == Data([2]))
    }

    @Test(arguments: RecordingFormat.allCases)
    func publishesWithoutReplacingEarlierClips(_ format: RecordingFormat) throws {
        let folder = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = RecordingFile(directory: folder, date: Date(), format: format)
        let original = file.suggestedURL
        try Data([1]).write(to: original)
        try Data([2]).write(to: file.workingURL)
        let published = try file.publish()
        #expect(published.lastPathComponent.hasSuffix("-2.\(format.fileExtension)"))
        #expect(try Data(contentsOf: published) == Data([2]))
        #expect(try Data(contentsOf: original) == Data([1]))
        #expect(!FileManager.default.fileExists(atPath: file.workingURL.path))
    }
}

@MainActor
@Test func recordingRecoveryMenus() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults)
    let delegate = AppDelegate()
    func status() -> NSMenu { AppMenuBuilder.statusMenu(settings: settings, target: delegate) }
    let menu = status()
    let action = #selector(AppDelegate.recoverRecordingFromMenu)
    let item = try #require(menu.items.first { $0.action == action })
    let capture = try #require(AppMenuBuilder.captureMenu(delegate: delegate).submenu)
    let other = try #require(capture.items.first { $0.action == action })
    #expect(item.isHidden && other.isHidden)
    delegate.recoveryMenu.setAvailable(until: Date(timeIntervalSinceNow: 3600))
    #expect(!item.isHidden && !other.isHidden)
    let rebuilt = status()
    let replacement = try #require(rebuilt.items.first { $0.action == action })
    #expect(!replacement.isHidden)
    settings.setMenuBarEntry(.recording, hidden: true)
    #expect(!status().items.contains { $0.action == action })
    #expect(!other.isHidden)
    delegate.recoveryMenu.setAvailable(until: Date(timeIntervalSinceNow: -1))
    #expect(replacement.isHidden && other.isHidden)
    delegate.recoveryMenu.setAvailable(until: Date(timeIntervalSinceNow: 0.05))
    #expect(!replacement.isHidden && !other.isHidden)
    for _ in 0..<200 {
        if other.isHidden { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(replacement.isHidden && other.isHidden)
}
