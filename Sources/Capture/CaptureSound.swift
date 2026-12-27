import AppKit
import AVFAudio

@MainActor
final class CaptureSound {
    enum Event { case screenshot, tool }

    // CoreAudio system effects live outside the named NSSound search paths.
    static let systemURL = URL(fileURLWithPath:
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
    )

    typealias Play = () -> Bool
    private let makeShutter: () -> Play
    private lazy var shutter = makeShutter()
    private let standard: () -> Void

    init(makeShutter: @escaping () -> Play = {
        let player = try? AVAudioPlayer(contentsOf: CaptureSound.systemURL)
        player?.volume = 1
        player?.prepareToPlay()
        return { player?.play() ?? false }
    }, standard: @escaping () -> Void = {
        if NSSound(named: "Grab")?.play() != true { NSSound.beep() }
    }) {
        self.makeShutter = makeShutter
        self.standard = standard
    }

    func play(_ event: Event, enabled: Bool) {
        guard enabled else { return }
        if event == .screenshot, shutter() { return }
        standard()
    }
}
