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

    @Test func onlySuccessfulScreenshotRequestsUseTheSharedPlayer() {
        var loads = 0
        var attempts = 0
        var standardSounds = 0
        let sound = CaptureSound(makeShutter: {
            loads += 1
            return {
                attempts += 1
                return attempts > 1
            }
        }, standard: { standardSounds += 1 })

        sound.play(.screenshot, enabled: false)
        sound.play(.tool, enabled: false)
        #expect(standardSounds == 0)
        sound.play(.tool, enabled: true)
        #expect(standardSounds == 1)
        #expect(loads == 0)

        sound.play(.screenshot, enabled: true)
        #expect(standardSounds == 2)
        sound.play(.screenshot, enabled: true)
        sound.play(.screenshot, enabled: false)
        #expect(loads == 1)
        #expect(attempts == 2)
        #expect(standardSounds == 2)
    }
}
