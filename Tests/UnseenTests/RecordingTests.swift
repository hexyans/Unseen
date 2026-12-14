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
        #expect(state.start(at: 60) == true)
        #expect(state.elapsed(at: 61) == 1)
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
