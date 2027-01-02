import Foundation

extension AppSettings {
    /// Every persisted preference, as a plist-friendly dictionary.
    func exportPreferences() -> [String: Any] {
        var payload: [String: Any] = [:]
        for key in Self.exportedKeys {
            if let value = defaults.object(forKey: key) { payload[key] = value }
        }
        // A backup must also be readable after startup repaired invalid values.
        payload[Key.glassOpacity] = glassOpacity
        payload[Key.pollInterval] = clipboard.pollInterval
        payload[Key.maxItems] = clipboard.maxItems
        payload[Key.retentionDays] = clipboard.retentionDays
        payload[Key.maxImageBytes] = clipboard.maxImageBytes
        payload[Key.autoImportEnabled] = album.autoImportEnabled
        payload[Key.autoImportKeepOriginal] = album.autoImportKeepOriginal
        payload[Key.autoPrivacyScan] = capture.autoPrivacyScan
        // A portable profile must not reveal a private file or select an
        // unrelated picture already stored on the destination Mac.
        payload[Key.privacyWallpaper] = (privacy.wallpaper.customID == nil ? privacy.wallpaper : .automatic).rawValue
        payload[Key.privacyRequiresAuthentication] = privacy.requiresAuthentication
        payload[Key.privacyHidesCursor] = privacy.hidesCursor
        payload[Key.privacyPreventsSleep] = privacy.preventsSleep
        payload[Key.privacyKeepsDisplayAwake] = privacy.keepsDisplayAwake
        for (key, value) in shortcuts.values { payload[key] = value }
        return payload
    }

    func writePreferences(to url: URL) throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: exportPreferences(),
            format: .xml,
            options: 0
        )
        try data.write(to: url, options: .atomic)
    }

    func readPreferences(from url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let payload = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        // Validate the entire input before writing. A partial import could
        // otherwise change retention and delete history on the following reload.
        try Self.validatePreferences(payload)
        let usesFullLayerOpacity = payload[Key.fullBackgroundOpacity] as? Bool == true
        for (key, value) in payload where Self.exportedKeys.contains(key) {
            switch key {
            case Key.glassOpacity where usesFullLayerOpacity:
                defaults.set(GlassOpacityRuntime.defaultValue, forKey: key)
            case Key.panelOpacity where usesFullLayerOpacity:
                defaults.set(GlassOpacityRuntime.panelDefaultValue, forKey: key)
            default:
                defaults.set(value, forKey: key)
            }
        }
        reloadFromDefaults()
    }

    /// Wipe every preference and re-read the defaults.
    func resetAll() {
        for key in Self.exportedKeys.union([Key.watchedFolderPath]) {
            defaults.removeObject(forKey: key)
        }
        reloadFromDefaults()
        restoreDefaultHotKeys()
    }

    static let defaultMaxImageBytes = 8 * 1024 * 1024
    static let defaultPollInterval = 0.4
    static let minimumPollInterval = 0.1

    static func storedMaxItems(in defaults: UserDefaults) -> Int {
        guard let count = preferenceInteger(defaults.object(forKey: Key.maxItems)), count > 0 else {
            return defaultMaxItems
        }
        return count
    }

    static func storedMaxImageBytes(in defaults: UserDefaults) -> Int {
        guard let bytes = preferenceInteger(defaults.object(forKey: Key.maxImageBytes)), bytes > 0 else {
            return defaultMaxImageBytes
        }
        return bytes
    }

    static func storedPollInterval(in defaults: UserDefaults) -> Double {
        guard let interval = preferenceDouble(defaults.object(forKey: Key.pollInterval)),
              interval.isFinite, interval >= minimumPollInterval else {
            return defaultPollInterval
        }
        return interval
    }

    /// UserDefaults.integer(forKey:) converts true into one day. Never let a
    /// value of the wrong type authorize deleting retained clips on launch.
    static func storedRetentionDays(in defaults: UserDefaults) -> Int {
        max(0, preferenceInteger(defaults.object(forKey: Key.retentionDays)) ?? 0)
    }

    static func preferenceBoolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    static func preferenceInteger(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number)
    }

    static func preferenceDouble(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    private static func validatePreferences(_ payload: [String: Any]) throws {
        let invalid = CocoaError(.propertyListReadCorrupt)
        for (key, value) in payload where exportedKeys.contains(key) {
            if let number = value as? NSNumber, !number.doubleValue.isFinite { throw invalid }
            switch key {
            case Key.maxItems:
                guard let count = preferenceInteger(value), count > 0 else { throw invalid }
            case Key.maxImageBytes:
                guard let bytes = preferenceInteger(value), bytes > 0 else { throw invalid }
            case Key.pollInterval:
                guard let interval = preferenceDouble(value),
                      interval.isFinite, interval >= minimumPollInterval else { throw invalid }
            case Key.retentionDays:
                guard let days = preferenceInteger(value), days >= 0 else { throw invalid }
            case Key.privacyWallpaper:
                guard let raw = value as? String, let choice = PrivacyWallpaper(rawValue: raw),
                      choice.customID == nil else { throw invalid }
            case Key.autoImportEnabled, Key.autoImportKeepOriginal, Key.autoPrivacyScan, Key.privacyRequiresAuthentication,
                 Key.privacyHidesCursor, Key.privacyPreventsSleep, Key.privacyKeepsDisplayAwake:
                guard preferenceBoolean(value) != nil else { throw invalid }
            default:
                break
            }
        }
        for fields in globalShortcuts {
            let (code, mask) = fields.storedKeys
            if let value = payload[code], preferenceInteger(value).flatMap(UInt16.init(exactly:)) == nil { throw invalid }
            if let value = payload[mask], preferenceInteger(value).flatMap(UInt32.init(exactly:)) == nil { throw invalid }
        }
    }
}
