import Foundation

extension AppSettings {
    enum Key {
        static let pollInterval = "pollInterval"
        static let maxItems = "maxItems"
        static let retentionDays = "retentionDays"
        static let ignoreConcealed = "ignoreConcealed"
        static let ignorePasswordManagers = "ignorePasswordManagers"
        static let privacyWallpaper = "privacyWallpaper"
        static let privacyRequiresAuthentication = "privacyRequiresAuthentication"
        static let privacyHidesCursor = "privacyHidesCursor"
        static let privacyPreventsSleep = "privacyPreventsSleep"
        static let privacyKeepsDisplayAwake = "privacyKeepsDisplayAwake"
        static let captureImages = "captureImages"
        static let maxImageBytes = "maxImageBytes"
        static let autoPaste = "autoPaste"
        static let ignoredBundleIDs = "ignoredBundleIDs"
        static let hotKeyEnabled = "hotKeyEnabled"
        static let hotKeyKeyCode = "hotKeyKeyCode"
        static let hotKeyModifiers = "hotKeyModifiers"
        static let pinHotKeyEnabled = "pinHotKeyEnabled"
        static let pinHotKeyKeyCode = "pinHotKeyKeyCode"
        static let pinHotKeyModifiers = "pinHotKeyModifiers"
        static let screenshotHotKeyEnabled = "screenshotHotKeyEnabled"
        static let screenshotHotKeyKeyCode = "screenshotHotKeyKeyCode"
        static let screenshotHotKeyModifiers = "screenshotHotKeyModifiers"
        static let ocrHotKeyEnabled = "ocrHotKeyEnabled"
        static let ocrHotKeyKeyCode = "ocrHotKeyKeyCode"
        static let ocrHotKeyModifiers = "ocrHotKeyModifiers"
        static let scrollHotKeyEnabled = "scrollHotKeyEnabled"
        static let scrollHotKeyKeyCode = "scrollHotKeyKeyCode"
        static let scrollHotKeyModifiers = "scrollHotKeyModifiers"
        static let recordHotKeyEnabled = "recordHotKeyEnabled"
        static let recordHotKeyKeyCode = "recordHotKeyKeyCode"
        static let recordHotKeyModifiers = "recordHotKeyModifiers"
        static let colorPickerHotKeyEnabled = "colorPickerHotKeyEnabled"
        static let colorPickerHotKeyKeyCode = "colorPickerHotKeyKeyCode"
        static let colorPickerHotKeyModifiers = "colorPickerHotKeyModifiers"
        static let beautifyHotKeyEnabled = "beautifyHotKeyEnabled"
        static let beautifyHotKeyKeyCode = "beautifyHotKeyKeyCode"
        static let beautifyHotKeyModifiers = "beautifyHotKeyModifiers"
        static let instantWindowHotKeyEnabled = "instantWindowHotKeyEnabled"
        static let instantWindowHotKeyKeyCode = "instantWindowHotKeyKeyCode"
        static let instantWindowHotKeyModifiers = "instantWindowHotKeyModifiers"
        static let instantFullScreenHotKeyEnabled = "instantFullScreenHotKeyEnabled"
        static let instantFullScreenHotKeyKeyCode = "instantFullScreenHotKeyKeyCode"
        static let instantFullScreenHotKeyModifiers = "instantFullScreenHotKeyModifiers"
        static let windowHotKeyEnabled = "windowHotKeyEnabled"
        static let windowHotKeyKeyCode = "windowHotKeyKeyCode"
        static let windowHotKeyModifiers = "windowHotKeyModifiers"
        static let fullScreenHotKeyEnabled = "fullScreenHotKeyEnabled"
        static let fullScreenHotKeyKeyCode = "fullScreenHotKeyKeyCode"
        static let fullScreenHotKeyModifiers = "fullScreenHotKeyModifiers"
        static let keyDisplayHotKeyEnabled = "keyDisplayHotKeyEnabled"
        static let keyDisplayHotKeyKeyCode = "keyDisplayHotKeyKeyCode"
        static let keyDisplayHotKeyModifiers = "keyDisplayHotKeyModifiers"
        static let capturePresetHotKeyKeyCode = "capturePresetHotKeyKeyCode"
        static let capturePresetHotKeyModifiers = "capturePresetHotKeyModifiers"
        static let delayCaptureHotKeyKeyCode = "delayCaptureHotKeyKeyCode"
        static let delayCaptureHotKeyModifiers = "delayCaptureHotKeyModifiers"
        static let multiWindowHotKeyKeyCode = "multiWindowHotKeyKeyCode"
        static let multiWindowHotKeyModifiers = "multiWindowHotKeyModifiers"
        static let cameraHotKeyKeyCode = "cameraHotKeyKeyCode"
        static let cameraHotKeyModifiers = "cameraHotKeyModifiers"
        static let windowResizeHotKeyKeyCode = "windowResizeHotKeyKeyCode"
        static let windowResizeHotKeyModifiers = "windowResizeHotKeyModifiers"
        static let windowPlacementHotKeyKeyCode = "windowPlacementHotKeyKeyCode"
        static let windowPlacementHotKeyModifiers = "windowPlacementHotKeyModifiers"
        static let privacyScreenHotKeyKeyCode = "privacyScreenHotKeyKeyCode"
        static let privacyScreenHotKeyModifiers = "privacyScreenHotKeyModifiers"
        static let openSettingsHotKeyKeyCode = "openSettingsHotKeyKeyCode"
        static let openSettingsHotKeyModifiers = "openSettingsHotKeyModifiers"
        static let pinClipboardHotKeyKeyCode = "pinClipboardHotKeyKeyCode"
        static let pinClipboardHotKeyModifiers = "pinClipboardHotKeyModifiers"
        static let togglePinsHotKeyKeyCode = "togglePinsHotKeyKeyCode"
        static let togglePinsHotKeyModifiers = "togglePinsHotKeyModifiers"
        static let openPinsHotKeyKeyCode = "openPinsHotKeyKeyCode"
        static let openPinsHotKeyModifiers = "openPinsHotKeyModifiers"
        static let instantCaptureSound = "instantCaptureSound"
        static let instantCaptureVisualCue = "instantCaptureVisualCue"
        static let instantCaptureAlsoSave = "instantCaptureAlsoSave"
        // 相册 · 监听文件夹
        static let autoImportEnabled = "autoImportEnabled"
        static let watchedFolderPath = "watchedFolderPath"
        static let autoImportKeepOriginal = "autoImportKeepOriginal"
        static let autoImportRespectSubfolders = "autoImportRespectSubfolders"
        static let autoImportOnlyImages = "autoImportOnlyImages"
        static let autoImportOpenPanel = "autoImportOpenPanel"
        static let recordingFormat = "recordingFormat"
        static let recordingFrameRate = "recordingFrameRate"
        static let recordingBitrate = "recordingBitrate"
        static let recordingSystemAudio = "recordingSystemAudio"
        static let recordingMicrophone = "recordingMicrophone"
        static let colorPickerFormat = "colorPickerFormat"
        static let cameraOverlayEnabled = "cameraOverlayEnabled"
        static let cameraOverlayPosition = "cameraOverlayPosition"
        static let cameraOverlaySize = "cameraOverlaySize"
        static let keyDisplayEnabled = "keyDisplayEnabled"
        static let keyDisplayPosition = "keyDisplayPosition"
        static let keyDisplayDuration = "keyDisplayDuration"
        static let captureDirectoryPath = "captureDirectoryPath"
        static let captureFormat = "captureFormat"
        static let captureSaveAlsoCopy = "captureSaveAlsoCopy"
        static let captureSound = "captureSound"
        static let captureCursor = "captureCursor"
        static let captureCornerRadiusEnabled = "captureCornerRadiusEnabled"
        static let captureCornerRadius = "captureCornerRadius"
        static let captureShadowEnabled = "captureShadowEnabled"
        static let captureShadowSize = "captureShadowSize"
        static let captureShadowStyle = "captureShadowStyle"
        static let showCrosshair = "showCrosshair"
        static let showLoupe = "showLoupe"
        static let autoPrivacyScan = "autoPrivacyScan"
        static let timeOfDelayScreenshots = "timeOfDelayScreenshots"
        static let presetCaptureWidth = "presetCaptureWidth"
        static let presetCaptureHeight = "presetCaptureHeight"
        static let showInDock = "showInDock"
        static let menuBarIconVisible = "menuBarIconVisible"
        /// Which rows the status-bar menu shows, in `MenuBarEntry.rawValue`
        /// order. Missing entries are appended; 设置 / 退出 are always last.
        static let menuBarItemOrder = "menuBarItemOrder"
        /// `MenuBarEntry.rawValue` strings hidden from the status-bar menu.
        /// Pinned entries cannot be hidden.
        static let menuBarHiddenItems = "menuBarHiddenItems"
        /// `MenuBarEntry.rawValue` → user-chosen status-menu label. Missing or
        /// blank entries use the canonical `MenuBarEntry.title`.
        static let menuBarCustomTitles = "menuBarCustomTitles"
        static let pinScrollZoom = "pinScrollZoom"
        static let pinCommandScrollOpacity = "pinCommandScrollOpacity"
        static let pinScrollInverted = "pinScrollInverted"
        static let appearanceStyle = "appearanceStyle"
        static let appearanceTheme = "appearanceTheme"
        static let backgroundStyle = "backgroundStyle"
        static let monochromeIcons = "monochromeIcons"
        static let glassOpacity = "glassOpacity"
        static let fullBackgroundOpacity = "fullBackgroundOpacity"
        /// 外观 → 主题 → 板块不透明度: the three column cards' layer. Same units
        /// and range as `glassOpacity`, but a separate key with its own slider.
        static let panelOpacity = "panelOpacity"

        // MARK: 截图 / 标注 / 滚图 / OCR（2026-10 设置页重构）
        static let defaultCaptureMode = "defaultCaptureMode"
        static let annotationColorHex = "annotationColorHex"
        static let annotationLineWidth = "annotationLineWidth"
        static let annotationFontSize = "annotationFontSize"
        static let annotationHiddenTools = "annotationHiddenTools"
        static let annotationToolOrder = "annotationToolOrder"
        /// Overlay-local annotation-tool shortcuts: `AnnotationTool.rawValue` →
        /// `["keyCode": Int, "modifiers": Int]`. A missing tool uses its shipped
        /// default and `0 / 0` is the grey placeholder.
        static let annotationToolHotKeys = "annotationToolHotKeys"
        static let scrollCaptureInterval = "scrollCaptureInterval"
        static let scrollCaptureMaxFrames = "scrollCaptureMaxFrames"
        static let scrollCaptureShowsHUD = "scrollCaptureShowsHUD"
        static let ocrLanguage = "ocrLanguage"
        static let ocrDetectBarcodes = "ocrDetectBarcodes"
        static let ocrAutoCopy = "ocrAutoCopy"
        static let recentPickedColors = "recentPickedColors"
    }

    static let defaultMaxItems = 1000

    static let factoryDefaults: [String: Any] = {
        var values: [String: Any] = [
            Key.pollInterval: 0.4,
            Key.maxItems: defaultMaxItems,
            Key.retentionDays: 0,
            Key.ignoreConcealed: false,
            Key.ignorePasswordManagers: false,
            Key.privacyWallpaper: PrivacyWallpaper.automatic.rawValue,
            Key.privacyRequiresAuthentication: false,
            Key.privacyHidesCursor: true,
            Key.privacyPreventsSleep: true,
            Key.privacyKeepsDisplayAwake: true,
            Key.captureImages: true,
            Key.maxImageBytes: 8 * 1024 * 1024,
            Key.autoPaste: true,
            Key.ignoredBundleIDs: [String](),
            Key.hotKeyEnabled: true,
            Key.pinHotKeyEnabled: true,
            Key.screenshotHotKeyEnabled: true,
            Key.ocrHotKeyEnabled: true,
            Key.scrollHotKeyEnabled: true,
            Key.recordHotKeyEnabled: true,
            Key.colorPickerHotKeyEnabled: true,
            Key.beautifyHotKeyEnabled: true,
            Key.instantWindowHotKeyEnabled: true,
            Key.instantFullScreenHotKeyEnabled: true,
            Key.windowHotKeyEnabled: true,
            Key.fullScreenHotKeyEnabled: true,
            Key.keyDisplayHotKeyEnabled: true,
            Key.instantCaptureSound: true,
            Key.instantCaptureVisualCue: true,
            Key.instantCaptureAlsoSave: false,
            // Watching starts once a user chooses their own folder.
            Key.autoImportEnabled: false,
            Key.watchedFolderPath: "",
            Key.autoImportKeepOriginal: true,
            Key.autoImportRespectSubfolders: false,
            Key.autoImportOnlyImages: false,
            Key.autoImportOpenPanel: false,
            Key.recordingFormat: "mp4",
            Key.recordingFrameRate: 30,
            Key.recordingBitrate: 12_000_000,
            Key.recordingSystemAudio: false,
            Key.recordingMicrophone: false,
            Key.colorPickerFormat: "hex",
            Key.cameraOverlayEnabled: false,
            Key.cameraOverlayPosition: "bottomRight",
            Key.cameraOverlaySize: "medium",
            Key.keyDisplayEnabled: false,
            Key.keyDisplayPosition: "bottomCenter",
            Key.keyDisplayDuration: 2.0,
            Key.captureDirectoryPath: "~/Desktop",
            Key.captureFormat: "png",
            Key.captureSaveAlsoCopy: true,
            Key.captureSound: true,
            Key.captureCursor: false,
            Key.captureCornerRadiusEnabled: true,
            Key.captureCornerRadius: AppSettings.defaultExportCornerRadius,
            Key.captureShadowEnabled: true,
            Key.captureShadowSize: AppSettings.defaultExportShadowSize,
            Key.captureShadowStyle: ScreenshotShadowStyle.light.rawValue,
            Key.showCrosshair: true,
            Key.showLoupe: true,
            Key.autoPrivacyScan: false,
            Key.timeOfDelayScreenshots: 3,
            Key.presetCaptureWidth: 600,
            Key.presetCaptureHeight: 400,
            Key.showInDock: true,
            Key.menuBarIconVisible: true,
            Key.menuBarItemOrder: MenuBarEntry.defaultOrder.map(\.rawValue),
            Key.menuBarHiddenItems: [String](),
            Key.menuBarCustomTitles: AppSettings.defaultMenuBarCustomTitles,
            Key.pinScrollZoom: true,
            Key.pinCommandScrollOpacity: true,
            Key.pinScrollInverted: false,
            Key.appearanceStyle: "glass",
            Key.appearanceTheme: AppAppearanceTheme.harborDark.rawValue,
            Key.backgroundStyle: AppBackgroundStyle.defaultValue.rawValue,
            Key.monochromeIcons: true,
            Key.panelOpacity: GlassOpacityRuntime.panelDefaultValue,
            Key.defaultCaptureMode: "region",
            Key.annotationColorHex: "",
            Key.annotationLineWidth: 0.0,
            Key.annotationFontSize: 20.0,
            Key.annotationHiddenTools: [String](),
            Key.annotationToolOrder: AppSettings.defaultAnnotationToolOrder,
            Key.annotationToolHotKeys: [String: [String: Int]](),
            Key.scrollCaptureInterval: ScrollCaptureController.defaultInterval,
            Key.scrollCaptureMaxFrames: 200,
            Key.scrollCaptureShowsHUD: true,
            Key.ocrLanguage: "zh+en",
            Key.ocrDetectBarcodes: true,
            Key.ocrAutoCopy: false,
            Key.recentPickedColors: [String]()
        ]
        for shortcut in globalShortcuts {
            values[shortcut.storedKeys.0] = Int(shortcut.factory.keyCode)
            values[shortcut.storedKeys.1] = Int(shortcut.factory.modifiers)
        }
        return values
    }()

    /// A watched folder belongs to this Mac. Glass opacity also has a legacy
    /// fallback that is evaluated separately from the registration domain.
    static let exportedKeys = Set(factoryDefaults.keys).subtracting([Key.watchedFolderPath]).union([Key.glassOpacity])
}
