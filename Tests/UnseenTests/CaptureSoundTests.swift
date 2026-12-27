import AVFAudio
import Foundation
import Testing
@testable import Unseen

@MainActor
struct CaptureSoundTests {
    @Test func systemEffectDecodesWhenAvailable() throws {
        let url = CaptureSound.systemURL
        #expect(url.lastPathComponent == "Screen Capture.aif")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let file = try AVAudioFile(forReading: url)
        #expect(file.length > 0)
    }

    @Test func respectsMuteAndRetriesAfterFailure() {
        var attempts = 0
        var fallbacks = 0
        let sound = CaptureSound(playEffect: {
            attempts += 1
            return attempts > 1
        }, fallback: { fallbacks += 1 })
        sound.play(enabled: false)
        #expect(attempts == 0)
        #expect(fallbacks == 0)
        sound.play(enabled: true)
        sound.play(enabled: true)
        #expect(attempts == 2)
        #expect(fallbacks == 1)
    }
}
