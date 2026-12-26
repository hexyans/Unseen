import Foundation

/// Operations that must dismiss the history panel before starting.
enum CaptureCommand: Equatable {
    case selection(CaptureMode), instant(InstantCaptureKind)
    case ocr, scroll, record, colorPicker, beautify, preset, delay, multiWindow
}

enum AppCommand: Equatable {
    case capture(CaptureCommand)
    case show(NavigationSection), showAlbumSettings
    case showPanel, hidePanel, togglePanel
    case pin, pinClipboard, togglePins
    case resize(pid_t?), place(pid_t?, WindowPlacementMode), releasePlacement, cancelPlacement
    case privacyScreen, toggleKeyDisplay, toggleCamera, recoverRecording, quit
}

@MainActor
struct AppCommandRouter {
    struct Binding {
        let press: () -> Void
        var release: (() -> Void)?
        var cancel: () -> Void = {}
    }

    let hidePanel: () -> Void
    let perform: (AppCommand) -> Void

    func connect(to model: AppModel) {
        model.onRequestPrivacyScreen = { send(.privacyScreen) }
        model.onRequestCapture = { send(.capture(.selection($0))) }
        model.onRequestClose = { send(.hidePanel) }
        model.onRequestMainWindow = { send(.show(.history)) }
        model.onRequestQuit = { send(.quit) }
        model.onRequestOpenPanel = { send(.showPanel) }
        model.onRequestOpenAlbumSettings = { send(.showAlbumSettings) }
    }

    func send(_ command: AppCommand) {
        if case .capture = command { hidePanel() }
        perform(command)
    }

    /// Resolve the frontmost application on each press, never at registration.
    func binding(for action: HotKeyAction, controlOnly: Bool, target: @escaping () -> pid_t?) -> Binding? {
        func bind(_ command: AppCommand) -> Binding { Binding(press: { send(command) }) }
        switch action {
        case .openPanel: return bind(.togglePanel)
        case .pinLastImage: return bind(.pin)
        case .screenshot: return bind(.capture(.selection(.region)))
        case .windowCapture: return bind(.capture(.selection(.window)))
        case .fullScreenCapture: return bind(.capture(.selection(.fullScreen)))
        case .instantWindow: return bind(.capture(.instant(.window)))
        case .instantFullScreen: return bind(.capture(.instant(.fullScreen)))
        case .ocr: return bind(.capture(.ocr))
        case .scroll: return bind(.capture(.scroll))
        case .record: return bind(.capture(.record))
        case .colorPicker: return bind(.capture(.colorPicker))
        case .beautify: return bind(.capture(.beautify))
        case .capturePreset: return bind(.capture(.preset))
        case .delayCapture: return bind(.capture(.delay))
        case .multiWindowCapture: return bind(.capture(.multiWindow))
        case .keyDisplay: return bind(.toggleKeyDisplay)
        case .windowResize: return Binding(press: { send(.resize(target())) })
        case .windowPlacement:
            return Binding(
                press: { send(.place(target(), controlOnly ? .controlHeld : .held)) },
                release: { send(.releasePlacement) },
                cancel: { send(.cancelPlacement) }
            )
        case .privacyScreen: return bind(.privacyScreen)
        case .cameraOverlay: return bind(.toggleCamera)
        case .openSettings: return bind(.show(.settings))
        case .pinClipboard: return bind(.pinClipboard)
        case .togglePins: return bind(.togglePins)
        case .openPins: return bind(.show(.pins))
        case .scrollEscape, .scrollReturn, .scrollSpace, .scrollOCR, .scrollEnter, .recordingReturn, .recordingEnter:
            return nil // Capture sessions own these temporary registrations.
        }
    }
}
