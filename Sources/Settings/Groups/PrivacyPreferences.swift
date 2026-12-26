import Foundation
import Observation

@MainActor
@Observable
final class PrivacyPreferences {
    private typealias Key = AppSettings.Key
    private let defaults: UserDefaults

    @ObservationIgnored var onWallpaperChange: (() -> Void)?
    var wallpaper: PrivacyWallpaper {
        didSet {
            defaults.set(wallpaper.rawValue, forKey: Key.privacyWallpaper)
            if oldValue != wallpaper { onWallpaperChange?() }
        }
    }
    var requiresAuthentication: Bool {
        didSet { defaults.set(requiresAuthentication, forKey: Key.privacyRequiresAuthentication) }
    }
    var hidesCursor: Bool {
        didSet { defaults.set(hidesCursor, forKey: Key.privacyHidesCursor) }
    }
    var preventsSleep: Bool {
        didSet { defaults.set(preventsSleep, forKey: Key.privacyPreventsSleep) }
    }
    var keepsDisplayAwake: Bool {
        didSet { defaults.set(keepsDisplayAwake, forKey: Key.privacyKeepsDisplayAwake) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        wallpaper = defaults.string(forKey: Key.privacyWallpaper).flatMap(PrivacyWallpaper.init(rawValue:)) ?? .automatic
        requiresAuthentication = AppSettings.preferenceBoolean(defaults.object(forKey: Key.privacyRequiresAuthentication)) ?? false
        hidesCursor = AppSettings.preferenceBoolean(defaults.object(forKey: Key.privacyHidesCursor)) ?? true
        preventsSleep = AppSettings.preferenceBoolean(defaults.object(forKey: Key.privacyPreventsSleep)) ?? true
        keepsDisplayAwake = AppSettings.preferenceBoolean(defaults.object(forKey: Key.privacyKeepsDisplayAwake)) ?? true
    }

    func reload() {
        let stored = PrivacyPreferences(defaults: defaults)
        wallpaper = stored.wallpaper
        requiresAuthentication = stored.requiresAuthentication
        hidesCursor = stored.hidesCursor
        preventsSleep = stored.preventsSleep
        keepsDisplayAwake = stored.keepsDisplayAwake
    }
}
