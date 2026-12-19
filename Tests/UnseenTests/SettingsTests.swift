import Carbon.HIToolbox
import Foundation
import Testing
@testable import Unseen

@MainActor
struct SettingsTests {
    private func withSettings(_ body: (AppSettings, UserDefaults, String) throws -> Void) throws {
        let suite = "UnseenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(AppSettings(defaults: defaults), defaults, suite)
    }

    @Test func factoryProfilePreservesExistingReleaseDefaults() throws {
        let url = try #require(Bundle.module.url(forResource: "Defaults-1.6.4", withExtension: "plist",
                                                 subdirectory: "Fixtures"))
        var profile = try #require(try PropertyListSerialization.propertyList(
            from: Data(contentsOf: url), format: nil
        ) as? [String: Any])
        profile["captureShadowStyle"] = "light"
        profile["privacyWallpaper"] = "automatic"
        profile["privacyRequiresAuthentication"] = false
        profile["privacyHidesCursor"] = true
        profile["privacyPreventsSleep"] = true
        profile["privacyKeepsDisplayAwake"] = true
        profile["privacyScreenHotKeyKeyCode"] = kVK_ANSI_P
        profile["privacyScreenHotKeyModifiers"] = optionKey | shiftKey
        let savedOrder = try #require(profile["menuBarItemOrder"] as? [String])
        var upgradedOrder = savedOrder
        upgradedOrder.insert("privacyScreen", at: try #require(savedOrder.firstIndex(of: "about")))
        try withSettings { settings, _, _ in
            #expect(settings.captureShadowStyle == .light)
            profile["menuBarItemOrder"] = upgradedOrder
            #expect((profile as NSDictionary).isEqual(to: settings.exportPreferences()))
            settings.recordHotKeyModifiers = 0
            settings.recordingSystemAudio = true
            try settings.readPreferences(from: url)
            #expect(settings.menuBarOrderValue.map(\.rawValue) == upgradedOrder)
            profile["menuBarItemOrder"] = savedOrder
            #expect((profile as NSDictionary).isEqual(to: settings.exportPreferences()))
        }
    }

    @Test func privacyWallpaperKeepsItsLocalIdentityButNeverExportsIt() throws {
        try withSettings { settings, defaults, _ in
            let raw = "custom:\(UUID().uuidString)"
            let choice = try #require(PrivacyWallpaper(rawValue: raw))
            settings.privacyWallpaper = choice
            #expect(AppSettings(defaults: defaults).privacyWallpaper.rawValue == raw)
            #expect(settings.exportPreferences()["privacyWallpaper"] as? String == "automatic")
            let root = try makeTestDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appendingPathComponent("preferences.plist")
            try PropertyListSerialization.data(fromPropertyList: ["privacyWallpaper": raw],
                                                format: .xml, options: 0).write(to: url)
            #expect(throws: (any Error).self) { try settings.readPreferences(from: url) }
            #expect(settings.privacyWallpaper == choice)
            #expect(PrivacyWallpaper(rawValue: "custom:../image.png") == nil)
        }
    }

    @Test func privacyScreenPreferencesSurviveRestartBackupAndReset() throws {
        try withSettings { settings, defaults, _ in
            let root = try makeTestDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appendingPathComponent("privacy.plist")
            #expect(settings.privacyScreenHotKeyConfiguration == .privacyScreen)
            #expect(MenuBarEntry.privacyScreen.hotKeyID == .privacyScreen)
            #expect(HotKeyGroup.tools.members.contains(.privacyScreen))
            settings.privacyWallpaper = .custom(.legacy)
            #expect(defaults.string(forKey: "privacyWallpaper") == "custom")
            #expect(AppSettings(defaults: defaults).privacyWallpaper == .custom(.legacy))
            #expect(settings.exportPreferences()["privacyWallpaper"] as? String == "automatic")
            settings.privacyWallpaper = .wide
            settings.privacyRequiresAuthentication = true
            settings.privacyHidesCursor = false
            settings.privacyPreventsSleep = false
            settings.privacyKeepsDisplayAwake = false
            let reopened = AppSettings(defaults: defaults)
            #expect(reopened.privacyWallpaper == .wide && reopened.privacyRequiresAuthentication)
            try reopened.writePreferences(to: url)
            reopened.resetAll()
            #expect(reopened.privacyWallpaper == .automatic && !reopened.privacyRequiresAuthentication)
            #expect(reopened.privacyHidesCursor && reopened.privacyPreventsSleep && reopened.privacyKeepsDisplayAwake)
            try reopened.readPreferences(from: url)
            #expect(reopened.privacyWallpaper == .wide && reopened.privacyRequiresAuthentication)
            #expect(!reopened.privacyHidesCursor && !reopened.privacyPreventsSleep && !reopened.privacyKeepsDisplayAwake)

            for invalid in [["privacyRequiresAuthentication": "no"], ["privacyWallpaper": "unknown"], ["privacyWallpaper": "custom"]] {
                try PropertyListSerialization.data(fromPropertyList: invalid, format: .xml, options: 0).write(to: url)
                #expect(throws: (any Error).self) { try reopened.readPreferences(from: url) }
                #expect(reopened.privacyRequiresAuthentication && reopened.privacyWallpaper == .wide)
            }
        }
    }

    @Test func disablingShadowsPreservesStyleAcrossRestarts() throws {
        try withSettings { settings, defaults, _ in
            settings.captureShadowStyle = .dark
            settings.captureShadowEnabled = false
            let reopened = AppSettings(defaults: defaults)
            #expect(reopened.captureShadowStyle == .dark)
            #expect(reopened.screenshotDecoration.shadowSize == 0)
            reopened.captureShadowEnabled = true
            #expect(reopened.screenshotDecoration.shadowStyle == .dark)
            #expect(reopened.screenshotDecoration.shadowSize > 0)
        }
    }

    @Test func shortcutFieldsRoundTripAndResetIndependently() throws {
        try withSettings { settings, defaults, suite in
            #expect((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
            let ids = HotKeyBindingID.allCases.filter(\.isGlobal)
            #expect(ids.count == 24)
            #expect(Set(AppSettings.globalShortcuts.map(\.id)) == Set(ids))
            let temporary: Set<HotKeyAction> = [
                .scrollEscape, .scrollReturn, .scrollSpace, .scrollOCR, .scrollEnter,
                .recordingReturn, .recordingEnter
            ]
            #expect(Set(AppSettings.globalShortcuts.map(\.action)) == Set(HotKeyAction.allCases).subtracting(temporary))
            var keys: Set<String> = []
            for (index, id) in ids.enumerated() {
                let fields = try #require(AppSettings.globalShortcutFields(for: id))
                #expect(settings.hotKeyState(id).configuration == fields.factory)
                keys.insert(fields.storedKeys.0)
                keys.insert(fields.storedKeys.1)
                settings[keyPath: fields.keyCode] = 9 + index
                settings[keyPath: fields.modifiers] = Int(HotKeyConfiguration.default.modifiers)
            }
            #expect(keys.count == ids.count * 2)
            #expect(keys.isSubset(of: AppSettings.exportedKeys))
            let reopened = AppSettings(defaults: defaults)
            for (index, id) in ids.enumerated() {
                #expect(reopened.hotKeyState(id).configuration.keyCode == UInt32(9 + index))
                reopened.restoreDefaultHotKey(id)
                #expect(reopened.hotKeyState(id).configuration == settingsFactory(id))
            }
            let persisted = Set((defaults.persistentDomain(forName: suite) ?? [:]).keys)
            #expect(keys.isDisjoint(with: persisted))
        }
    }

    private func settingsFactory(_ id: HotKeyBindingID) -> HotKeyConfiguration? {
        AppSettings.globalShortcutFields(for: id)?.factory
    }

    @Test func backupPreservesControlsAndKeepsFolderLocal() throws {
        try withSettings { settings, _, _ in
            let root = try makeTestDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let backup = root.appendingPathComponent("preferences.plist")
            let original = settings.exportPreferences()
            #expect(Set(original.keys) == AppSettings.exportedKeys)
            settings.watchedFolderPath = "/local/private"
            settings.maxItems = 350
            settings.recordingMicrophone = true
            settings.captureShadowStyle = .dark
            settings.scrollHotKeyEnabled = false
            settings.setAnnotationToolConfiguration(.unbound, for: .text)
            try settings.writePreferences(to: backup)
            #expect(settings.exportPreferences()[AppSettings.Key.watchedFolderPath] == nil)
            settings.resetAll()
            #expect(settings.captureShadowStyle == .light)
            #expect(settings.maxItems == 1000 && settings.watchedFolderPath.isEmpty)
            #expect(!settings.recordingMicrophone && settings.scrollHotKeyEnabled)
            settings.watchedFolderPath = "/new/mac"
            try settings.readPreferences(from: backup)
            #expect(settings.captureShadowStyle == .dark)
            #expect(settings.maxItems == 350 && settings.recordingMicrophone)
            #expect(!settings.hotKeyState(.scroll).enabled)
            #expect(settings.annotationToolConfiguration(.text) == .unbound)
            #expect(settings.watchedFolderPath == "/new/mac")
        }
    }

    @Test func invalidImportCannotEmptyHistoryOrPartiallyChangePreferences() throws {
        try withSettings { settings, defaults, _ in
            let root = try makeTestDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appendingPathComponent("invalid.plist")
            for invalid in [0, -1, "oops", false] as [Any] {
                let payload: [String: Any] = ["maxItems": invalid, "retentionDays": 1]
                try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0).write(to: url)
                #expect(throws: (any Error).self) { try settings.readPreferences(from: url) }
                #expect(settings.maxItems == 1000 && settings.retentionDays == 0)
                #expect(defaults.integer(forKey: "maxItems") == 1000)
            }
        }
    }

    @Test func malformedStoredValuesHaveSafeFallbacks() throws {
        try withSettings { _, defaults, _ in
            defaults.set(-1, forKey: AppSettings.Key.maxItems)
            defaults.set("unknown", forKey: AppSettings.Key.captureShadowStyle)
            defaults.set("unknown", forKey: AppSettings.Key.privacyWallpaper)
            defaults.set("no", forKey: AppSettings.Key.privacyHidesCursor)
            defaults.set(-1, forKey: AppSettings.Key.recordHotKeyKeyCode)
            defaults.set(Int.max, forKey: AppSettings.Key.pinHotKeyModifiers)
            defaults.set(["text": ["keyCode": Int.max, "modifiers": 1]], forKey: AppSettings.Key.annotationToolHotKeys)
            let reopened = AppSettings(defaults: defaults)
            #expect(reopened.maxItems == 1000)
            #expect(reopened.captureShadowStyle == .light)
            #expect(reopened.privacyWallpaper == .automatic && reopened.privacyHidesCursor)
            #expect(reopened.exportPreferences()[AppSettings.Key.privacyWallpaper] as? String == "automatic")
            #expect(reopened.recordHotKeyConfiguration == .unbound)
            #expect(reopened.pinHotKeyConfiguration == .unbound)
            #expect(reopened.annotationToolConfiguration(.text) == .annotationTool(.text))
        }
    }

    @Test func invalidLocalPreferencesCannotPruneHistoryOrAuthorizeRemoval() throws {
        try withSettings { _, defaults, _ in
            let root = try makeTestDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let db = try Database(path: root.appendingPathComponent("history.sqlite").path)
            let id = try db.upsert(payload: ClipPayload(kind: .text, text: "preserve", fileURLs: []),
                                   at: Date().addingTimeInterval(-7 * 86_400))
            defaults.set(true, forKey: AppSettings.Key.retentionDays)
            defaults.set("yes", forKey: AppSettings.Key.autoImportEnabled)
            defaults.set("broken", forKey: AppSettings.Key.autoImportKeepOriginal)
            let settings = AppSettings(defaults: defaults)
            let model = AppModel(settings: settings, storageDirectory: root)
            #expect(settings.retentionDays == 0)
            #expect(!settings.autoImportEnabled)
            #expect(settings.autoImportKeepOriginal)
            #expect(model.items.map(\.id) == [id])
            #expect(try db.item(id: id)?.text == "preserve")

            let backup = root.appendingPathComponent("recovered.plist")
            try settings.writePreferences(to: backup)
            try settings.readPreferences(from: backup)
            #expect(settings.retentionDays == 0 && settings.autoImportKeepOriginal)
        }
    }
}
