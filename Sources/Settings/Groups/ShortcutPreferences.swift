import Foundation
import Observation

@MainActor
@Observable
final class ShortcutPreferences {
    private typealias Key = AppSettings.Key
    private let defaults: UserDefaults

    // One observable table for the global profile. Individual persisted keys remain unchanged.
    var values: [String: Int]
    var hotKeyEnabled: Bool {
        didSet { defaults.set(hotKeyEnabled, forKey: Key.hotKeyEnabled) }
    }
    var pinHotKeyEnabled: Bool {
        didSet { defaults.set(pinHotKeyEnabled, forKey: Key.pinHotKeyEnabled) }
    }
    var screenshotHotKeyEnabled: Bool {
        didSet { defaults.set(screenshotHotKeyEnabled, forKey: Key.screenshotHotKeyEnabled) }
    }
    var ocrHotKeyEnabled: Bool {
        didSet { defaults.set(ocrHotKeyEnabled, forKey: Key.ocrHotKeyEnabled) }
    }
    var scrollHotKeyEnabled: Bool {
        didSet { defaults.set(scrollHotKeyEnabled, forKey: Key.scrollHotKeyEnabled) }
    }
    var recordHotKeyEnabled: Bool {
        didSet { defaults.set(recordHotKeyEnabled, forKey: Key.recordHotKeyEnabled) }
    }
    var colorPickerHotKeyEnabled: Bool {
        didSet { defaults.set(colorPickerHotKeyEnabled, forKey: Key.colorPickerHotKeyEnabled) }
    }
    var beautifyHotKeyEnabled: Bool {
        didSet { defaults.set(beautifyHotKeyEnabled, forKey: Key.beautifyHotKeyEnabled) }
    }
    var instantWindowHotKeyEnabled: Bool {
        didSet { defaults.set(instantWindowHotKeyEnabled, forKey: Key.instantWindowHotKeyEnabled) }
    }
    var instantFullScreenHotKeyEnabled: Bool {
        didSet { defaults.set(instantFullScreenHotKeyEnabled, forKey: Key.instantFullScreenHotKeyEnabled) }
    }
    var windowHotKeyEnabled: Bool {
        didSet { defaults.set(windowHotKeyEnabled, forKey: Key.windowHotKeyEnabled) }
    }
    var fullScreenHotKeyEnabled: Bool {
        didSet { defaults.set(fullScreenHotKeyEnabled, forKey: Key.fullScreenHotKeyEnabled) }
    }
    var keyDisplayHotKeyEnabled: Bool {
        didSet { defaults.set(keyDisplayHotKeyEnabled, forKey: Key.keyDisplayHotKeyEnabled) }
    }
    /// Overlay-local tool shortcuts. The overlay reads this group through
    /// `annotationToolConfiguration(_:)`; it is not a Carbon registration.
    var annotationToolHotKeys: [String: [String: Int]] {
        didSet { defaults.set(annotationToolHotKeys, forKey: Key.annotationToolHotKeys) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        values = AppSettings.storedShortcuts(in: defaults)
        hotKeyEnabled = defaults.bool(forKey: Key.hotKeyEnabled)
        pinHotKeyEnabled = defaults.bool(forKey: Key.pinHotKeyEnabled)
        screenshotHotKeyEnabled = defaults.bool(forKey: Key.screenshotHotKeyEnabled)
        ocrHotKeyEnabled = defaults.bool(forKey: Key.ocrHotKeyEnabled)
        scrollHotKeyEnabled = defaults.bool(forKey: Key.scrollHotKeyEnabled)
        recordHotKeyEnabled = defaults.bool(forKey: Key.recordHotKeyEnabled)
        colorPickerHotKeyEnabled = defaults.bool(forKey: Key.colorPickerHotKeyEnabled)
        beautifyHotKeyEnabled = defaults.bool(forKey: Key.beautifyHotKeyEnabled)
        instantWindowHotKeyEnabled = defaults.bool(forKey: Key.instantWindowHotKeyEnabled)
        instantFullScreenHotKeyEnabled = defaults.bool(forKey: Key.instantFullScreenHotKeyEnabled)
        windowHotKeyEnabled = defaults.bool(forKey: Key.windowHotKeyEnabled)
        fullScreenHotKeyEnabled = defaults.bool(forKey: Key.fullScreenHotKeyEnabled)
        keyDisplayHotKeyEnabled = defaults.bool(forKey: Key.keyDisplayHotKeyEnabled)
        annotationToolHotKeys = AppSettings.normalizedAnnotationToolHotKeys(
            defaults.object(forKey: Key.annotationToolHotKeys)
        )
    }

    func reload() {
        let stored = ShortcutPreferences(defaults: defaults)
        values = stored.values
        hotKeyEnabled = stored.hotKeyEnabled
        pinHotKeyEnabled = stored.pinHotKeyEnabled
        screenshotHotKeyEnabled = stored.screenshotHotKeyEnabled
        ocrHotKeyEnabled = stored.ocrHotKeyEnabled
        scrollHotKeyEnabled = stored.scrollHotKeyEnabled
        recordHotKeyEnabled = stored.recordHotKeyEnabled
        colorPickerHotKeyEnabled = stored.colorPickerHotKeyEnabled
        beautifyHotKeyEnabled = stored.beautifyHotKeyEnabled
        instantWindowHotKeyEnabled = stored.instantWindowHotKeyEnabled
        instantFullScreenHotKeyEnabled = stored.instantFullScreenHotKeyEnabled
        windowHotKeyEnabled = stored.windowHotKeyEnabled
        fullScreenHotKeyEnabled = stored.fullScreenHotKeyEnabled
        keyDisplayHotKeyEnabled = stored.keyDisplayHotKeyEnabled
        annotationToolHotKeys = stored.annotationToolHotKeys
    }
}
