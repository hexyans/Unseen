import Foundation
import Testing
@testable import Unseen

@MainActor
struct RecordingSessionTests {
    private final class Stream: ActiveRecording {
        var state = RecordingState.recording
        var streamError: String?
        var warning: String?
        var audioLevels = RecordingAudioLevels()
        var onStateChange: ((RecordingState) -> Void)?
        var onStreamInterrupted: (() -> Void)?
        var saves = 0
        var discards = 0
        var whileFinalizing: (() -> Void)?
        var stopError: Error?
        var cancelError: Error?
        func elapsedText(at date: Date) -> String { "00:03" }
        func pause() -> Bool { state = .paused; onStateChange?(state); return true }
        func resume() -> Bool { state = .recording; onStateChange?(state); return true }
        func stop(date: Date) async throws -> RecordingResult {
            saves += 1
            await Task.yield()
            if let stopError { throw stopError }
            state = .finished
            onStateChange?(state)
            whileFinalizing?()
            return RecordingResult(
                url: URL(fileURLWithPath: "/synthetic.mp4"), elapsed: 3,
                pixelSize: CGSize(width: 10, height: 20), framesWritten: 2, framesDropped: 0,
                microphone: false, systemAudio: false, audioWarning: nil
            )
        }
        func cancel() async throws {
            discards += 1
            if let cancelError { throw cancelError }
            state = .idle
            onStateChange?(state)
        }
    }

    @MainActor
    private final class Fixture {
        var key: (() -> Void)?
        var events: [RecordingSession.Event] = []
        lazy var session = RecordingSession(
            setStopKey: { [weak self] in self?.key = $0 },
            onEvent: { [weak self] in self?.events.append($0) }
        )
        let stream = Stream()

        func start() async {
            let task = session.begin(displayID: 42, region: nil) { [stream] in stream }
            await task?.value
        }
    }

    @Test func stopDuringStartupSavesOnceWithoutStartingAuxiliaryTools() async {
        let fixture = Fixture()
        let session = fixture.session
        var finalizing = false
        fixture.stream.whileFinalizing = {
            finalizing = true
            #expect(session.isBusy && session.cancel() == nil && session.stop() == nil)
            #expect(session.begin(displayID: 5, region: nil) { Stream() } == nil)
        }
        defer { fixture.stream.whileFinalizing = nil }
        let starting = session.begin(displayID: 42, region: nil) {
            await Task.yield()
            return fixture.stream
        }
        session.togglePause()
        let stopping = session.stop()
        session.stop()
        session.togglePause()
        #expect(session.isBusy && fixture.stream.saves == 0)
        await starting?.value
        await stopping?.value
        #expect(finalizing && fixture.stream.saves == 1 && fixture.stream.discards == 0)
        #expect(session.state == .finished && !session.isBusy && !session.isActive)
        #expect(fixture.key == nil && session.displayID == nil)
        #expect(fixture.events.contains { if case .saved = $0 { true } else { false } })
        #expect(!fixture.events.contains { if case .started = $0 { true } else { false } })
    }

    @Test func stoppingWhileWaitingForTheFirstFrameReportsSaveFailureOnce() async {
        let fixture = Fixture()
        let session = fixture.session
        fixture.stream.stopError = RecordingError.noFramesCaptured
        let starting = session.begin(displayID: 42, region: nil) {
            // Setup has started, but the recorder has not returned a frame.
            session.stop()
            await Task.yield()
            return fixture.stream
        }
        await starting?.value
        #expect(fixture.stream.saves == 1 && fixture.stream.discards == 0)
        #expect(session.state == .idle && !session.isBusy && fixture.key == nil)
        let failures = fixture.events.filter { if case .failed = $0 { true } else { false } }
        #expect(failures.count == 1)
        #expect(!fixture.events.contains { if case .saved = $0 { true } else { false } })
    }

    @Test func startupPauseUsesLatestRequestAndDoesNotCarryIntoAnotherRecording() async {
        let fixture = Fixture()
        let session = fixture.session
        let starting = session.begin(displayID: 42, region: nil) { fixture.stream }
        session.togglePause()
        await starting?.value
        #expect(session.state == .paused && fixture.stream.state == .paused)
        await session.cancel()?.value
        let second = Stream()
        let retry = session.begin(displayID: 1, region: nil) { second }
        session.togglePause()
        session.togglePause()
        await retry?.value
        #expect(session.state == .recording && second.state == .recording)
        await session.cancel()?.value
    }

    @Test func cancellingOrFailingDuringStartupClearsPendingStop() async {
        let fixture = Fixture()
        let session = fixture.session
        let starting = session.begin(displayID: 42, region: nil) { fixture.stream }
        session.stop()
        session.cancel()
        session.stop()
        await starting?.value
        #expect(fixture.stream.discards == 1 && fixture.stream.saves == 0)
        let failed = session.begin(displayID: 2, region: nil) { throw RecordingError.noDisplay }
        session.stop()
        await failed?.value
        #expect(session.state == .idle && !session.isBusy)
        let next = Stream()
        await session.begin(displayID: 3, region: nil) { next }?.value
        #expect(session.isActive && next.saves == 0 && session.state == .recording)
        await session.cancel()?.value
    }

    @Test func cancelDuringStartKeepsOtherCapturesBlockedUntilCleanup() async {
        let fixture = Fixture()
        let session = fixture.session
        let starting = session.begin(displayID: 42, region: nil) {
            try Task.checkCancellation()
            return fixture.stream
        }
        #expect(session.isBusy && session.state == .recording)
        session.cancel()
        #expect(session.state == .idle && session.isBusy)
        let duplicate = session.begin(displayID: 2, region: nil) { fixture.stream }
        #expect(duplicate == nil)
        await starting?.value
        #expect(!session.isBusy && session.displayID == nil)
        #expect(fixture.key == nil && fixture.stream.saves == 0)
        #expect(fixture.events.contains { if case .cancelled = $0 { true } else { false } })
    }

    @Test func cancelledStartupDiscardsAStreamEvenIfItIgnoresCancellation() async {
        let fixture = Fixture()
        let session = fixture.session
        let starting = session.begin(displayID: 42, region: nil) { fixture.stream }
        session.cancel()
        await starting?.value
        #expect(fixture.stream.discards == 1 && fixture.stream.saves == 0)
        #expect(!session.isActive && !session.isBusy && fixture.key == nil)
        #expect(!fixture.events.contains { if case .started = $0 { true } else { false } })
    }

    @Test func privacyPauseAndRepeatedStopsKeepOneSave() async {
        let fixture = Fixture()
        let session = fixture.session
        session.setPrivacyScreenActive(true)
        await fixture.start()
        #expect(fixture.key == nil && session.isActive)
        session.setPrivacyScreenActive(false)
        #expect(fixture.key != nil)
        session.togglePause()
        #expect(session.state == .paused && session.elapsedText == "00:03")
        let queuedStop = fixture.key
        session.setPrivacyScreenActive(true)
        queuedStop?()
        #expect(fixture.key == nil && session.state == .paused && !session.isBusy)
        session.setPrivacyScreenActive(false)
        session.togglePause()
        #expect(session.state == .recording && fixture.key != nil)
        let saving = session.stop()
        #expect(session.isBusy && fixture.key == nil)
        session.stop()
        session.cancel()
        session.setPrivacyScreenActive(false)
        #expect(fixture.key == nil)
        await saving?.value
        #expect(session.state == .finished && session.elapsedText == "00:03")
        #expect(fixture.stream.saves == 1 && fixture.stream.discards == 0)
        #expect(!session.isBusy && session.displayID == nil)
    }

    @Test func cancelAndLateStreamCallbacksCannotAffectTheNextSession() async {
        let fixture = Fixture()
        await fixture.start()
        let session = fixture.session
        let oldStop = fixture.key
        let oldInterrupt = fixture.stream.onStreamInterrupted
        let oldChange = fixture.stream.onStateChange
        let cancelling = session.cancel()
        session.cancel()
        session.stop()
        await cancelling?.value
        #expect(fixture.stream.discards == 1 && fixture.stream.saves == 0 && fixture.key == nil)
        let next = Stream()
        await session.begin(displayID: 2, region: nil) { next }?.value
        oldStop?()
        oldChange?(.idle)
        oldInterrupt?()
        #expect(session.state == .recording && session.displayID == 2 && !session.isBusy)
        await session.cancel()?.value
        #expect(next.discards == 1 && next.saves == 0)
    }

    @Test func failedSetupCanRetryAndDiscardFailureDoesNotClaimSuccess() async {
        let fixture = Fixture()
        let session = fixture.session
        await session.begin(displayID: 1, region: nil) { throw RecordingError.noDisplay }?.value
        #expect(session.state == .idle && session.displayID == nil && !session.isBusy)
        #expect(fixture.key == nil)
        fixture.events.removeAll()
        fixture.stream.warning = "synthetic warning"
        await fixture.start()
        #expect(fixture.events.contains {
            if case .started(let message) = $0 { message == "synthetic warning" } else { false }
        })
        fixture.stream.cancelError = RecordingError.noFramesCaptured
        await session.cancel()?.value
        #expect(fixture.events.contains {
            if case .failed(_, let title) = $0 { title == "无法删除未完成的录像" } else { false }
        })
        #expect(!fixture.events.contains { if case .cancelled = $0 { true } else { false } })
        #expect(session.state == .idle && !session.isBusy && fixture.key == nil)
    }

    @Test func interruptedBeforeRegistrationRejectsReentryDuringFinalization() async throws {
        let fixture = Fixture()
        let session = fixture.session
        fixture.stream.streamError = "early interruption"
        var checked = false
        fixture.stream.whileFinalizing = {
            // The engine has emitted .finished but has not returned its file yet.
            checked = true
            #expect(session.state == .finished && session.isBusy && !session.isActive)
            session.stop()
            session.cancel()
            let duplicate = session.begin(displayID: 2, region: nil) { Stream() }
            #expect(duplicate == nil)
        }
        defer { fixture.stream.whileFinalizing = nil }
        await fixture.start()
        let deadline = ContinuousClock.now + .seconds(2)
        while session.isBusy, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(checked && !session.isBusy && fixture.key == nil)
        #expect(fixture.stream.saves == 1 && fixture.stream.discards == 0)
        #expect(fixture.events.contains {
            if case .saved(_, let reason) = $0 { reason == "early interruption" } else { false }
        })
    }

    @Test func interruptedSaveRetainsReasonAndFailedStopResetsState() async {
        let fixture = Fixture()
        await fixture.start()
        fixture.stream.streamError = "interrupted"
        await fixture.session.stop()?.value
        #expect(fixture.events.contains {
            if case .saved(let result, let reason) = $0 { reason == "interrupted" && result.framesWritten == 2 }
            else { false }
        })
        let failed = Fixture()
        await failed.start()
        failed.stream.stopError = RecordingError.noFramesCaptured
        await failed.session.stop()?.value
        #expect(failed.session.state == .idle && !failed.session.isBusy && failed.key == nil)
        #expect(failed.events.contains { if case .failed = $0 { true } else { false } })
    }
}
