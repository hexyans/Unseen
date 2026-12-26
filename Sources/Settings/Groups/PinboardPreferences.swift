import Foundation
import Observation

@MainActor
@Observable
final class PinboardPreferences {
    private typealias Key = AppSettings.Key
    private let defaults: UserDefaults

    var scrollZoom: Bool {
        didSet { defaults.set(scrollZoom, forKey: Key.pinScrollZoom) }
    }
    var commandScrollOpacity: Bool {
        didSet { defaults.set(commandScrollOpacity, forKey: Key.pinCommandScrollOpacity) }
    }
    /// 指针反转: scroll up to zoom in on a pinned image. Off by default, which
    /// keeps the direction the app has always had (scroll down = larger).
    var scrollInverted: Bool {
        didSet { defaults.set(scrollInverted, forKey: Key.pinScrollInverted) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        scrollZoom = defaults.bool(forKey: Key.pinScrollZoom)
        commandScrollOpacity = defaults.bool(forKey: Key.pinCommandScrollOpacity)
        scrollInverted = defaults.bool(forKey: Key.pinScrollInverted)
    }

    func reload() {
        let stored = PinboardPreferences(defaults: defaults)
        scrollZoom = stored.scrollZoom
        commandScrollOpacity = stored.commandScrollOpacity
        scrollInverted = stored.scrollInverted
    }
}
