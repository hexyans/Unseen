import os
import Foundation
import Observation
import Testing
@testable import Unseen

@MainActor
struct PreferenceGroupTests {
    @Test func importAndResetKeepActiveGroupsAndBindings() throws {
        let suite = "UnseenTests.preferences.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = try makeTestDirectory()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let settings = AppSettings(defaults: defaults)
        defer { settings.resetAll() }
        let capture = settings.capture
        let clipboard = settings.clipboard
        let privacy = settings.privacy
        let shortcuts = settings.shortcuts
        let album = settings.album
        let recording = settings.recording
        let tools = settings.tools
        let annotation = settings.annotation
        let pinboard = settings.pinboard
        let backup = root.appendingPathComponent("backup.plist")
        let initialFormat = capture.format
        let initialLimit = clipboard.maxItems
        var wallpaperChanges = 0
        privacy.onWallpaperChange = { wallpaperChanges += 1 }
        capture.format = initialFormat == "png" ? "jpg" : "png"
        clipboard.maxItems = initialLimit + 1
        privacy.wallpaper = .wide
        shortcuts.hotKeyEnabled = false
        album.autoImportOpenPanel = true
        recording.microphone = true
        tools.ocrAutoCopy = true
        tools.ocrLanguage = "en"
        tools.ocrDetectBarcodes = false
        capture.defaultCaptureMode = "window"
        annotation.lineWidth = 4
        pinboard.scrollZoom = false
        try settings.writePreferences(to: backup)
        settings.resetAll()
        #expect(settings.capture === capture && settings.clipboard === clipboard && settings.privacy === privacy)
        #expect(clipboard.maxItems == initialLimit)
        #expect(capture.format == initialFormat)
        #expect(wallpaperChanges == 2)
        #expect(shortcuts.hotKeyEnabled && !album.autoImportOpenPanel)
        #expect(!recording.microphone && !tools.ocrAutoCopy)
        #expect(annotation.lineWidth == 0 && pinboard.scrollZoom)
        #expect(TextRecognitionRuntime.languages == TextRecognition.languages(for: "zh+en"))
        #expect(TextRecognitionRuntime.detectsBarcodes)
        #expect(NavigationDefaults.captureMode == .region)
        #expect(AnnotationDefaults.lineWidth == nil)
        try settings.readPreferences(from: backup)
        #expect(clipboard.maxItems == initialLimit + 1)
        #expect(capture.format != initialFormat)
        #expect(wallpaperChanges == 3)
        #expect(!shortcuts.hotKeyEnabled && album.autoImportOpenPanel)
        #expect(recording.microphone && tools.ocrAutoCopy)
        #expect(annotation.lineWidth == 4 && !pinboard.scrollZoom)
        #expect(TextRecognitionRuntime.languages == TextRecognition.languages(for: "en"))
        #expect(!TextRecognitionRuntime.detectsBarcodes)
        #expect(NavigationDefaults.captureMode == .window)
        #expect(AnnotationDefaults.lineWidth == 4)
        #expect(defaults.integer(forKey: "maxItems") == clipboard.maxItems)
        #expect(defaults.string(forKey: "captureFormat") == capture.format)
    }

    @Test func observationIsScopedToTheReadGroupAndProperty() throws {
        let suite = "UnseenTests.observation.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let changes = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = settings.recording.microphone
        } onChange: {
            changes.withLock { $0 += 1 }
        }
        settings.capture.sound.toggle()
        settings.recording.systemAudio.toggle()
        #expect(changes.withLock { $0 } == 0)
        settings.recording.microphone.toggle()
        #expect(changes.withLock { $0 } == 1)
    }
}
