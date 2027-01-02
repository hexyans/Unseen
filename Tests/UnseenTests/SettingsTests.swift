import AppKit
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

    @Test func annotationDigitsFollowVisibleToolsAndRespectOverrides() throws {
        try withSettings { settings, defaults, _ in
            let codes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                         kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0]
            let digits = codes.map { HotKeyConfiguration(keyCode: UInt32($0), modifiers: 0) }
            let tools: [AnnotationTool] = [.move, .arrow, .rectangle, .line, .ellipse,
                                          .pencil, .highlighter, .mosaic, .text, .note]
            #expect(settings.annotationShortcutRows.compactMap(\.annotationTool) == tools + [.counter, .sticker])
            for (tool, digit) in zip(tools, digits) {
                #expect(settings.annotationToolConfiguration(tool) == digit)
                #expect(settings.annotationTool(matching: digit) == tool)
                #expect(AppSettings.registeredConfiguration(enabled: true, digit) == nil)
            }
            #expect(settings.annotationToolConfiguration(.counter) == .unbound)
            #expect(settings.annotationToolConfiguration(.sticker) == .unbound)
            let commandTwo = HotKeyConfiguration(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(cmdKey))
            #expect(settings.annotationTool(matching: commandTwo) == nil)
            settings.setAnnotationToolConfiguration(commandTwo, for: .arrow)
            settings.setAnnotationToolConfiguration(.unbound, for: .rectangle)
            settings.setAnnotationToolConfiguration(digits[4], for: .pencil)
            let reopened = AppSettings(defaults: defaults)
            #expect(reopened.annotationTool(matching: commandTwo) == .arrow)
            #expect(reopened.annotationTool(matching: digits[1]) == nil)
            #expect(reopened.annotationTool(matching: digits[2]) == nil)
            #expect(reopened.annotationTool(matching: digits[4]) == .pencil)
            #expect(reopened.annotationTool(matching: digits[5]) == nil)

            reopened.restoreDefaultHotKey(.toolArrow)
            reopened.annotation.toolOrder = ["unknown", "sticker", "sticker", "arrow", "move"]
            reopened.annotation.hiddenTools = ["move", "sticker"]
            #expect(reopened.annotationShortcutRows.first == .toolArrow)
            #expect(reopened.annotationShortcutRows.last == .toolSticker)
            #expect(reopened.hotKeyState(.toolArrow).configuration == digits[0])
            #expect(reopened.annotationToolConfiguration(.move) == digits[1])
            #expect(reopened.annotationToolConfiguration(.sticker) == .unbound)
            #expect(reopened.annotationToolConfiguration(.rectangle) == .unbound)
            reopened.restoreDefaultHotKeys()
            #expect(reopened.annotationTool(matching: digits[2]) == .rectangle)
            #expect(reopened.shortcuts.annotationToolHotKeys.isEmpty)
        }
    }

    @Test func factoryProfilePreservesExistingReleaseDefaults() throws {
        let url = try #require(Bundle.module.url(forResource: "Defaults-1.6.4", withExtension: "plist",
                                                 subdirectory: "Fixtures"))
        var profile = try #require(try PropertyListSerialization.propertyList(
            from: Data(contentsOf: url), format: nil
        ) as? [String: Any])
        profile["captureShadowStyle"] = "light"
        profile["autoPrivacyScan"] = false
        profile["privacyWallpaper"] = "automatic"
        profile["privacyRequiresAuthentication"] = false
        profile["privacyHidesCursor"] = true
        profile["privacyPreventsSleep"] = true
        profile["privacyKeepsDisplayAwake"] = true
        profile["privacyScreenHotKeyKeyCode"] = kVK_ANSI_P
        profile["privacyScreenHotKeyModifiers"] = optionKey
        let savedOrder = try #require(profile["menuBarItemOrder"] as? [String])
        var upgradedOrder = savedOrder
        upgradedOrder.insert("privacyScreen", at: try #require(savedOrder.firstIndex(of: "about")))
        try withSettings { settings, _, _ in
            #expect(settings.capture.shadowStyle == .light)
            var factory = profile
            factory["menuBarItemOrder"] = upgradedOrder
            factory["appearanceTheme"] = "harborDark"
            factory["cameraHotKeyKeyCode"] = kVK_ANSI_T
            factory["cameraHotKeyModifiers"] = optionKey
            #expect((factory as NSDictionary).isEqual(to: settings.exportPreferences()))
            settings.recordHotKeyModifiers = 0
            settings.recording.systemAudio = true
            try settings.readPreferences(from: url)
            #expect(settings.menuBarOrderValue.map(\.rawValue) == upgradedOrder)
            #expect(settings.appearanceTheme == .system)
            #expect(settings.cameraHotKeyConfiguration == .unbound)
            #expect((profile as NSDictionary).isEqual(to: settings.exportPreferences()))
        }
    }

    @Test func privacyWallpaperKeepsItsLocalIdentityButNeverExportsIt() throws {
        try withSettings { settings, defaults, _ in
            let raw = "custom:\(UUID().uuidString)"
            let choice = try #require(PrivacyWallpaper(rawValue: raw))
            settings.privacy.wallpaper = choice
            #expect(AppSettings(defaults: defaults).privacy.wallpaper.rawValue == raw)
            #expect(settings.exportPreferences()["privacyWallpaper"] as? String == "automatic")
            let root = try makeTestDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appendingPathComponent("preferences.plist")
            try PropertyListSerialization.data(fromPropertyList: ["privacyWallpaper": raw],
                                                format: .xml, options: 0).write(to: url)
            #expect(throws: (any Error).self) { try settings.readPreferences(from: url) }
            #expect(settings.privacy.wallpaper == choice)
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
            settings.privacy.wallpaper = .custom(.legacy)
            #expect(defaults.string(forKey: "privacyWallpaper") == "custom")
            #expect(AppSettings(defaults: defaults).privacy.wallpaper == .custom(.legacy))
            #expect(settings.exportPreferences()["privacyWallpaper"] as? String == "automatic")
            settings.privacy.wallpaper = .wide
            settings.privacy.requiresAuthentication = true
            settings.privacy.hidesCursor = false
            settings.privacy.preventsSleep = false
            settings.privacy.keepsDisplayAwake = false
            let reopened = AppSettings(defaults: defaults)
            #expect(reopened.privacy.wallpaper == .wide && reopened.privacy.requiresAuthentication)
            try reopened.writePreferences(to: url)
            reopened.resetAll()
            #expect(reopened.privacy.wallpaper == .automatic && !reopened.privacy.requiresAuthentication)
            #expect(reopened.privacy.hidesCursor && reopened.privacy.preventsSleep && reopened.privacy.keepsDisplayAwake)
            try reopened.readPreferences(from: url)
            #expect(reopened.privacy.wallpaper == .wide && reopened.privacy.requiresAuthentication)
            #expect(!reopened.privacy.hidesCursor && !reopened.privacy.preventsSleep && !reopened.privacy.keepsDisplayAwake)

            for invalid in [["privacyRequiresAuthentication": "no"], ["privacyWallpaper": "unknown"], ["privacyWallpaper": "custom"]] {
                try PropertyListSerialization.data(fromPropertyList: invalid, format: .xml, options: 0).write(to: url)
                #expect(throws: (any Error).self) { try reopened.readPreferences(from: url) }
                #expect(reopened.privacy.requiresAuthentication && reopened.privacy.wallpaper == .wide)
            }
        }
    }

    @Test func autoPrivacyScanIsOptInAndSurvivesBackupAndReset() throws {
        try withSettings { settings, defaults, _ in
            let root = try makeTestDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let backup = root.appendingPathComponent("settings.plist")
            let capture = settings.capture
            #expect(!capture.autoPrivacyScan)
            capture.autoPrivacyScan = true
            #expect(AppSettings(defaults: defaults).capture.autoPrivacyScan)
            try settings.writePreferences(to: backup)
            settings.resetAll()
            #expect(!capture.autoPrivacyScan)
            try settings.readPreferences(from: backup)
            #expect(capture.autoPrivacyScan)
            capture.autoPrivacyScan = false
            #expect(!AppSettings(defaults: defaults).capture.autoPrivacyScan)

            let invalid = ["autoPrivacyScan": "yes"]
            try PropertyListSerialization.data(fromPropertyList: invalid, format: .xml, options: 0).write(to: backup)
            #expect(throws: (any Error).self) { try settings.readPreferences(from: backup) }
            #expect(!capture.autoPrivacyScan)
            defaults.set("yes", forKey: "autoPrivacyScan")
            let reopened = AppSettings(defaults: defaults)
            #expect(!reopened.capture.autoPrivacyScan)
            #expect(reopened.exportPreferences()["autoPrivacyScan"] as? Bool == false)
        }
    }

    @Test func disablingShadowsPreservesStyleAcrossRestarts() throws {
        try withSettings { settings, defaults, _ in
            settings.capture.shadowStyle = .dark
            settings.capture.shadowEnabled = false
            let reopened = AppSettings(defaults: defaults)
            #expect(reopened.capture.shadowStyle == .dark)
            #expect(reopened.capture.screenshotDecoration.shadowSize == 0)
            reopened.capture.shadowEnabled = true
            #expect(reopened.capture.screenshotDecoration.shadowStyle == .dark)
            #expect(reopened.capture.screenshotDecoration.shadowSize > 0)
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

    @Test func statusMenuReflectsPlacementAndCameraBindings() throws {
        try withSettings { settings, defaults, _ in
            settings.setMenuBarTitle("放置", for: .windowPlacement)
            settings.setMenuBarTitle("画中画", for: .camera)
            let camera = try #require(AppSettings.globalShortcutFields(for: .camera))
            @MainActor func row(_ title: String) throws -> NSMenuItem {
                let saved = AppSettings(defaults: defaults)
                let menu = AppMenuBuilder.statusMenu(settings: saved, target: NSObject())
                return try #require(menu.item(withTitle: title))
            }

            let held = try row("放置")
            #expect(held.keyEquivalent == "⌃" && held.keyEquivalentModifierMask.isEmpty)
            #expect(held.badge == nil)
            #expect(held.toolTip == "按住 ⌃ Control，松开放置窗口")
            let initial = try row("画中画")
            #expect(initial.keyEquivalent == "t" && initial.keyEquivalentModifierMask == .option)

            settings.windowPlacementHotKeyKeyCode = kVK_ANSI_G
            settings.windowPlacementHotKeyModifiers = optionKey
            settings[keyPath: camera.keyCode] = kVK_ANSI_H
            settings[keyPath: camera.modifiers] = cmdKey | optionKey
            let rebound = try row("放置")
            #expect(rebound.keyEquivalent == "g" && rebound.keyEquivalentModifierMask == .option)
            #expect(rebound.badge == nil && rebound.toolTip == nil)
            let custom = try row("画中画")
            #expect(custom.keyEquivalent == "h" && custom.keyEquivalentModifierMask == [.command, .option])

            settings.windowPlacementHotKeyKeyCode = 0
            settings.windowPlacementHotKeyModifiers = 0
            settings[keyPath: camera.keyCode] = 0
            settings[keyPath: camera.modifiers] = 0
            for title in ["放置", "画中画"] {
                let cleared = try row(title)
                #expect(cleared.keyEquivalent.isEmpty && cleared.keyEquivalentModifierMask.isEmpty)
                #expect(cleared.badge == nil && cleared.toolTip == nil)
            }
            settings.restoreDefaultHotKey(.camera)
            settings.restoreDefaultHotKey(.windowPlacement)
            #expect(try row("画中画").keyEquivalent == "t")
            let restored = try row("放置")
            #expect(restored.keyEquivalent == "⌃" && restored.keyEquivalentModifierMask.isEmpty)
            #expect(restored.badge == nil && restored.toolTip == held.toolTip)
        }
    }

    @Test func backupPreservesControlsAndKeepsFolderLocal() throws {
        try withSettings { settings, _, _ in
            let root = try makeTestDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let backup = root.appendingPathComponent("preferences.plist")
            let original = settings.exportPreferences()
            #expect(Set(original.keys) == AppSettings.exportedKeys)
            settings.album.watchedFolderPath = "/local/private"
            settings.clipboard.maxItems = 350
            settings.recording.microphone = true
            settings.capture.shadowStyle = .dark
            settings.shortcuts.scrollHotKeyEnabled = false
            settings.setAnnotationToolConfiguration(.unbound, for: .text)
            try settings.writePreferences(to: backup)
            #expect(settings.exportPreferences()[AppSettings.Key.watchedFolderPath] == nil)
            settings.resetAll()
            #expect(settings.capture.shadowStyle == .light)
            #expect(settings.clipboard.maxItems == 1000 && settings.album.watchedFolderPath.isEmpty)
            #expect(!settings.recording.microphone && settings.shortcuts.scrollHotKeyEnabled)
            settings.album.watchedFolderPath = "/new/mac"
            try settings.readPreferences(from: backup)
            #expect(settings.capture.shadowStyle == .dark)
            #expect(settings.clipboard.maxItems == 350 && settings.recording.microphone)
            #expect(!settings.hotKeyState(.scroll).enabled)
            #expect(settings.annotationToolConfiguration(.text) == .unbound)
            #expect(settings.album.watchedFolderPath == "/new/mac")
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
                #expect(settings.clipboard.maxItems == 1000 && settings.clipboard.retentionDays == 0)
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
            #expect(reopened.clipboard.maxItems == 1000)
            #expect(reopened.capture.shadowStyle == .light)
            #expect(reopened.privacy.wallpaper == .automatic && reopened.privacy.hidesCursor)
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
            #expect(settings.clipboard.retentionDays == 0)
            #expect(!settings.album.autoImportEnabled)
            #expect(settings.album.autoImportKeepOriginal)
            #expect(model.history.items.map(\.id) == [id])
            #expect(try db.item(id: id)?.text == "preserve")

            let backup = root.appendingPathComponent("recovered.plist")
            try settings.writePreferences(to: backup)
            try settings.readPreferences(from: backup)
            #expect(settings.clipboard.retentionDays == 0 && settings.album.autoImportKeepOriginal)
        }
    }

    @Test func invalidImageLimitAndPollIntervalAreRejectedOnImportAndRepairedOnLaunch() throws {
        try withSettings { settings, defaults, _ in
            let root = try makeTestDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appendingPathComponent("invalid-clipboard.plist")
            settings.clipboard.maxImageBytes = 4 * 1024 * 1024
            settings.clipboard.pollInterval = 0.5

            for invalid in [0, -1, 1.5, "8MB", true] as [Any] {
                let payload: [String: Any] = ["maxImageBytes": invalid, "retentionDays": 7]
                try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0).write(to: url)
                #expect(throws: (any Error).self) { try settings.readPreferences(from: url) }
                #expect(settings.clipboard.maxImageBytes == 4 * 1024 * 1024)
                #expect(settings.clipboard.retentionDays == 0)
            }

            for invalid in [0, -0.5, 0.01, "0.4", true] as [Any] {
                let payload: [String: Any] = ["pollInterval": invalid, "retentionDays": 7]
                try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0).write(to: url)
                #expect(throws: (any Error).self) { try settings.readPreferences(from: url) }
                #expect(settings.clipboard.pollInterval == 0.5)
                #expect(settings.clipboard.retentionDays == 0)
            }

            for nonFinite in [Double.nan, Double.infinity] {
                let payload: [String: Any] = ["pollInterval": nonFinite, "retentionDays": 7]
                try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0).write(to: url)
                #expect(throws: (any Error).self) { try settings.readPreferences(from: url) }
                #expect(settings.clipboard.pollInterval == 0.5)
            }

            defaults.set(0, forKey: AppSettings.Key.maxImageBytes)
            defaults.set(0.01, forKey: AppSettings.Key.pollInterval)
            let repaired = AppSettings(defaults: defaults)
            #expect(repaired.clipboard.maxImageBytes == AppSettings.defaultMaxImageBytes)
            #expect(repaired.clipboard.pollInterval == AppSettings.defaultPollInterval)
            let exported = repaired.exportPreferences()
            #expect(exported[AppSettings.Key.maxImageBytes] as? Int == AppSettings.defaultMaxImageBytes)
            #expect(exported[AppSettings.Key.pollInterval] as? Double == AppSettings.defaultPollInterval)

            defaults.set("broken", forKey: AppSettings.Key.maxImageBytes)
            defaults.set(true, forKey: AppSettings.Key.pollInterval)
            let repairedTypes = AppSettings(defaults: defaults)
            #expect(repairedTypes.clipboard.maxImageBytes == AppSettings.defaultMaxImageBytes)
            #expect(repairedTypes.clipboard.pollInterval == AppSettings.defaultPollInterval)
        }
    }
}
