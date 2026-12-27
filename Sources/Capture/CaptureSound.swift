import AppKit
import AVFAudio

@MainActor
final class CaptureSound {
    // CoreAudio system effects live outside the named NSSound search paths.
    static let systemURL = URL(fileURLWithPath:
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
    )

    private let playEffect: () -> Bool
    private let fallback: () -> Void

    init(playEffect: (() -> Bool)? = nil, fallback: @escaping () -> Void = {
        if NSSound(named: "Grab")?.play() != true { NSSound.beep() }
    }) {
        self.fallback = fallback
        if let playEffect {
            self.playEffect = playEffect
            return
        }
        let player = try? AVAudioPlayer(contentsOf: Self.systemURL)
        player?.volume = 1
        player?.prepareToPlay()
        self.playEffect = { player?.play() ?? false }
    }

    func play(enabled: Bool) {
        guard enabled else { return }
        if !playEffect() { fallback() }
    }
}
