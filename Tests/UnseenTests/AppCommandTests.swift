import Foundation
import Testing
@testable import Unseen

@MainActor
struct AppCommandTests {
    @Test func globalProfileRoutesEveryBindingAndLeavesSessionKeysAlone() throws {
        let expected: [HotKeyBindingID: AppCommand] = [
            .openPanel: .togglePanel, .pin: .pin, .region: .capture(.selection(.region)),
            .window: .capture(.selection(.window)), .fullScreen: .capture(.selection(.fullScreen)),
            .instantWindow: .capture(.instant(.window)), .instantFullScreen: .capture(.instant(.fullScreen)),
            .ocr: .capture(.ocr), .scroll: .capture(.scroll), .record: .capture(.record),
            .colorPicker: .capture(.colorPicker), .beautify: .capture(.beautify),
            .capturePreset: .capture(.preset), .delayCapture: .capture(.delay),
            .multiWindow: .capture(.multiWindow), .keyDisplay: .toggleKeyDisplay,
            .windowResize: .resize(42), .windowPlacement: .place(42, .held),
            .privacyScreen: .privacyScreen, .camera: .toggleCamera, .openSettings: .show(.settings),
            .pinClipboard: .pinClipboard, .togglePins: .togglePins, .openPins: .show(.pins)
        ]
        var received: [AppCommand] = []
        let router = AppCommandRouter(hidePanel: {}, perform: { received.append($0) })
        #expect(Set(expected.keys) == Set(AppSettings.globalShortcuts.map(\.id)))
        for field in AppSettings.globalShortcuts {
            received.removeAll()
            let binding = router.binding(for: field.action, controlOnly: false, target: { 42 })
            binding?.press()
            let command = try #require(expected[field.id])
            #expect(received == [command])
            #expect((binding?.release != nil) == (field.id == .windowPlacement))
        }
        for action in HotKeyAction.allCases where !AppSettings.globalShortcuts.contains(where: { $0.action == action }) {
            #expect(router.binding(for: action, controlOnly: false, target: { nil }) == nil)
        }
    }

    @Test func placementResolvesTargetAtPressTimeAndForwardsReleaseAndCancellation() throws {
        var pid: Int32 = 7
        var received: [AppCommand] = []
        let router = AppCommandRouter(hidePanel: {}, perform: { received.append($0) })
        let binding = try #require(router.binding(for: .windowPlacement, controlOnly: true, target: { pid }))
        pid = 19
        binding.press()
        binding.release?()
        binding.press()
        binding.cancel()
        #expect(received == [.place(19, .controlHeld), .releasePlacement, .place(19, .controlHeld), .cancelPlacement])
    }

    @Test func menuAndShortcutHidePanelBeforeCaptureAndDistinguishShowFromToggle() {
        var received: [AppCommand] = []
        let delegate = AppDelegate()
        delegate.commands = AppCommandRouter(hidePanel: { received.append(.hidePanel) }, perform: { received.append($0) })
        delegate.openPanelFromMenu()
        delegate.commands.binding(for: .openPanel, controlOnly: false, target: { nil })?.press()
        delegate.captureWindowFromMenu()
        delegate.commands.binding(for: .windowCapture, controlOnly: false, target: { nil })?.press()
        delegate.instantWindowFromMenu()
        delegate.toggleCameraFromMenu()
        delegate.startPrivacyScreen()
        #expect(received == [.showPanel, .togglePanel, .hidePanel, .capture(.selection(.window)),
                             .hidePanel, .capture(.selection(.window)), .hidePanel, .capture(.instant(.window)),
                             .toggleCamera, .privacyScreen])
    }

    @Test func modelRequestsUseTheSameRouterWithoutOpeningWindows() throws {
        let root = try makeTestDirectory()
        let suite = "UnseenTests.commands.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let model = AppModel(settings: AppSettings(defaults: defaults), storageDirectory: root)
        var received: [AppCommand] = []
        let router = AppCommandRouter(hidePanel: { received.append(.hidePanel) }, perform: { received.append($0) })
        router.connect(to: model)
        model.onRequestCapture?(.region)
        model.onRequestPrivacyScreen?()
        model.onRequestOpenAlbumSettings?()
        model.onRequestOpenPanel?()
        model.onRequestClose?()
        model.onRequestMainWindow?()
        model.onRequestQuit?()
        #expect(received == [.hidePanel, .capture(.selection(.region)), .privacyScreen, .showAlbumSettings,
                             .showPanel, .hidePanel, .show(.history), .quit])
    }
}
