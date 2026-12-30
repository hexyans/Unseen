import CoreGraphics
import Foundation
import Testing
import os
@testable import Unseen

struct AsyncWindowPickTests {
    private let point = CGPoint(x: 50, y: 50)

    private func window(_ id: Int, layer: Int = 2, owner: String = "Editor",
                        pid: pid_t = 23, x: CGFloat = 0) -> WindowCandidate {
        WindowCandidate(windowNumber: id, bounds: CGRect(x: x, y: 0, width: 100, height: 100),
                        layer: layer, ownerPID: pid, ownerName: owner, isOwnedBySelf: false)
    }

    @MainActor
    @Test func layeredSearchOnlyMeasuresViableWindowsThroughTheFirstHit() async throws {
        let candidates = [
            window(1, pid: 7), window(2, layer: 3, owner: "LyricsX"), window(3, layer: -1),
            window(4, x: 200), window(5), window(6), window(7), window(8, pid: 7), window(9)
        ]
        let target = CGRect(x: 45, y: 30, width: 10, height: 40)
        let probes: [Int: WindowContentProbe] = [
            5: .empty, 6: .content(CGRect(x: 45, y: 0, width: 9, height: 100)),
            7: .content(CGRect(x: 0, y: 0, width: 30, height: 30)), 8: .content(target)
        ]
        let expected = WindowPicker.pick(at: point, candidates: candidates, ownPID: 7,
                                         ownCapturableWindowNumbers: [8], screenHeight: 100) {
            probes[$0.windowNumber] ?? .unavailable
        }
        var measured: [Int] = []
        let search = WindowPicker.Search(at: point, candidates: candidates, ownPID: 7,
                                         ownCapturableWindowNumbers: [8], screenHeight: 100)
        let result = await search.resolve { candidate in
            await Task.yield()
            measured.append(candidate.windowNumber)
            return probes[candidate.windowNumber] ?? .unavailable
        }
        let outcome = try #require(result)
        #expect(outcome == expected)
        #expect(measured == [5, 6, 7, 8])
        #expect(outcome.rows.map(\.reject) == [.ownWindow, .helperOverlay, .desktopNotWallpaper,
                                                .notUnderPointer, .emptyContent, .emptyContent, .contentElsewhere, nil])
        #expect(outcome.pick == WindowPick(candidate: candidates[7], rect: target, trimmed: true))
    }

    @Test func repeatedAdvanceKeepsThePendingCandidateAndRecordsEachRowOnce() async throws {
        let first = window(2), second = window(3)
        var search = WindowPicker.Search(at: point, candidates: [window(1, x: 200), first, second], ownPID: 7)
        #expect(search.advance() == .measure(first))
        #expect(search.advance() == .measure(first))
        #expect(search.advance(.empty) == .measure(second))
        #expect(search.advance() == .measure(second))
        let fallback = await search.resolve { candidate in
            #expect(candidate == second)
            return .unavailable
        }
        let outcome = try #require(fallback)
        #expect(outcome.pick == WindowPick(candidate: second, rect: second.bounds, trimmed: false))
        #expect(outcome.rows.map(\.windowNumber) == [1, 2, 3])
        let barelyTrimmed = CGRect(x: 5, y: 0, width: 95, height: 100)
        #expect(search.advance(.content(barelyTrimmed)) == .finished(outcome))
        #expect(search.advance(.empty) == .finished(outcome))
    }

    @Test func menuBarAndOrdinaryWindowsDoNotRequireMeasurement() async {
        let bar = window(2, layer: 24, owner: "Window Server")
        for candidates in [[window(1, layer: 25), bar, window(3)], [window(4, layer: 0), window(5)], []] {
            let search = WindowPicker.Search(at: point, candidates: candidates, ownPID: 7)
            let result = await search.resolve { _ in
                Issue.record("Unexpected window measurement")
                return .empty
            }
            #expect(result == WindowPicker.pick(at: point, candidates: candidates, ownPID: 7))
        }
    }

    private actor Prober {
        var measured: [Int] = []

        func run(_ search: WindowPicker.Search) async -> WindowPickOutcome? {
            await search.resolve { candidate in
                measured.append(candidate.windowNumber)
                await Task.yield()
                return .empty
            }
        }
    }

    @Test func failedSearchReturnsAnOutcomeOnTheCallingActor() async throws {
        let prober = Prober()
        let result = await prober.run(WindowPicker.Search(at: point, candidates: [window(1), window(2)], ownPID: 7))
        let outcome = try #require(result)
        #expect(outcome.pick == nil)
        #expect(outcome.rows.map(\.reject) == [.emptyContent, .emptyContent])
        #expect(await prober.measured == [1, 2])
    }

    @Test(arguments: [false, true])
    func cancellationNeverFallsBackToTheUnmeasuredFrame(beforeStart: Bool) async {
        let search = WindowPicker.Search(at: point, candidates: [window(1), window(2)], ownPID: 7)
        let task = Task {
            var calls = 0
            if beforeStart { withUnsafeCurrentTask { $0?.cancel() } }
            let outcome = await search.resolve { _ in
                calls += 1
                await Task.yield()
                withUnsafeCurrentTask { $0?.cancel() }
                return .unavailable
            }
            return (outcome, calls)
        }
        let (outcome, calls) = await task.value
        #expect(outcome == nil)
        #expect(calls == (beforeStart ? 0 : 1))
    }

    @Test func changedOwnerStopsTheSearchEvenWithOtherWindowsBehindIt() async throws {
        let first = window(1), next = window(2)
        var search = WindowPicker.Search(at: point, candidates: [first, next, window(3, layer: 0)], ownPID: 7)
        #expect(search.advance() == .measure(first))
        let result = await search.resolve { candidate in
            #expect(candidate == first)
            return .identityChanged
        }
        let outcome = try #require(result)
        #expect(outcome.pick == nil)
        #expect(outcome.rows.map(\.reject) == [.identityChanged])
        #expect(search.advance(.identityChanged) == .finished(outcome))
        #expect(search.advance() == .finished(outcome))
    }

    enum HoverChange: CaseIterable {
        case cancelled, sameStack, expired, screenFrame, primaryHeight, forced
    }

    @MainActor
    @Test func shiftValidationUsesGlobalFramesAndRequiresCompleteMetadata() {
        let screen = CGRect(x: 300, y: 20, width: 500, height: 400)
        let local = CGRect(x: 350, y: 50, width: 100, height: 80)
        let remote = CGRect(x: -200, y: -60, width: 130, height: 100)
        func row(_ id: Int, _ frame: CGRect, pid: Int = 7, layer: Int = 1) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer,
             kCGWindowBounds as String: DisplayCoordinates.flip(frame, primaryMaxY: 600).dictionaryRepresentation]
        }
        let selection = MultiWindowSelection()
        for id: CGWindowID in [2, 1, 3, 4, 5, 6, 7] {
            selection.toggle(id, frame: id == 2 ? local : remote, ownerPID: 7, layer: 1)
        }
        var unknown = row(6, remote)
        unknown[kCGWindowOwnerPID as String] = nil
        let rows = [row(1, remote), row(2, local), row(3, remote, pid: 8), row(4, remote, layer: 2),
                    row(5, remote.offsetBy(dx: 1, dy: 0)), unknown, row(8, remote)]
        let stack = OverlayWindowStack.decode(rows, screenFrame: screen, primaryHeight: 600,
                                              selectedIDs: Set(selection.windows.map(\.id)))
        #expect(stack.candidates.map(\.windowNumber) == [2])
        #expect(stack.candidates.first?.bounds == local.offsetBy(dx: -300, dy: -20))
        #expect(stack.selectedWindows.map(\.windowNumber) == [1, 2, 3, 4, 5])
        selection.keepMatching(stack.selectedWindows)
        #expect(selection.windows.map(\.id) == [2, 1])
        #expect(selection.windows.map(\.frame) == [local, remote])
        #expect(selection.invalidations == 1)
    }

    @Test func forcedPressDiscardsAnAlreadyCachedHoverMeasurement() async {
        let item = window(1)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let picker = WindowHoverPicker(read: { _, _ in
            OverlayWindowStack(candidates: [item])
        }, measure: { _ in
            calls.withLock { $0 += 1; return $0 == 1 ? .content(item.bounds) : .identityChanged }
        }, clock: { 1 })
        let hover = await picker.pick(at: point, screenFrame: item.bounds, primaryHeight: 100, ownWindows: [])
        let pressed = await picker.pick(at: point, screenFrame: item.bounds, primaryHeight: 100,
                                        ownWindows: [], refreshing: true)
        #expect(hover?.target?.candidate == item)
        #expect(pressed != nil && pressed?.target == nil)
        #expect(calls.withLock { $0 } == 2)
    }

    @Test func cancelledListReadDoesNotSeedTheHoverCache() async {
        let original = window(1, layer: 0)
        let replacement = window(2, layer: 0)
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let picker = WindowHoverPicker(read: { _, _ in
            let first = reads.withLock { $0 += 1; return $0 == 1 }
            if first { withUnsafeCurrentTask { $0?.cancel() } }
            let candidate = first ? original : replacement
            return OverlayWindowStack(candidates: [candidate])
        }, measure: { _ in
            Issue.record("Ordinary windows should not be measured")
            return .empty
        }, clock: { 1 })
        let first = Task {
            await picker.pick(at: point, screenFrame: original.bounds, primaryHeight: 100, ownWindows: [])
        }
        #expect(await first.value == nil)
        let next = await picker.pick(at: point, screenFrame: original.bounds, primaryHeight: 100, ownWindows: [])
        #expect(next?.target?.candidate == replacement)
        #expect(reads.withLock { $0 } == 2)
    }

    @Test(arguments: HoverChange.allCases)
    func lateHoverCannotReplaceTheLatestWindowOrItsCachedProbe(change: HoverChange) async {
        let original = window(1, owner: "Original")
        let replacement = window(1, owner: "Replacement", x: 10)
        let behind = window(2)
        let time = OSAllocatedUnfairLock(initialState: 1.0)
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let measured = OSAllocatedUnfairLock(initialState: [WindowCandidate]())
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (pause, resume) = AsyncStream<Void>.makeStream()
        let picker = WindowHoverPicker(read: { _, _ in
            let first = reads.withLock { $0 += 1; return $0 == 1 }
            return OverlayWindowStack(candidates: [first ? original : replacement, behind])
        }, measure: { candidate in
            let first = measured.withLock { $0.append(candidate); return $0.count == 1 }
            if first {
                signal.yield()
                for await _ in pause { break }
                return .empty
            }
            return .content(candidate.bounds)
        }, clock: { time.withLock { $0 } })

        let frame = original.bounds
        let early = Task {
            defer { signal.finish() }
            return await picker.pick(at: point, screenFrame: frame, primaryHeight: 100, ownWindows: [])
        }
        for await _ in started { break }
        if change == .cancelled {
            early.cancel()
            resume.finish()
            _ = await early.value
        }
        if change == .expired { time.withLock { $0 += 0.25 } }
        let screen = change == .screenFrame ? frame.offsetBy(dx: -100, dy: 0) : frame
        let height: CGFloat = change == .primaryHeight ? 200 : 100
        let refreshed = change != .sameStack && change != .cancelled
        let expected = refreshed ? replacement : original
        let current = await picker.pick(at: point, screenFrame: screen, primaryHeight: height, ownWindows: [],
                                        refreshing: change == .forced)
        resume.finish()
        let late = await early.value
        let cached = await picker.pick(at: point, screenFrame: screen, primaryHeight: height, ownWindows: [])
        #expect(late == nil)
        #expect(current?.target?.candidate == expected)
        #expect(current?.readAt == time.withLock { $0 })
        #expect(cached?.target?.candidate == expected)
        #expect(reads.withLock { $0 } == (refreshed ? 2 : 1))
        #expect(measured.withLock { $0 } == [original, expected])
    }
}
