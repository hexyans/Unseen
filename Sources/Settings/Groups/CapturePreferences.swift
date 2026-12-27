import Foundation
import Observation

@MainActor
@Observable
final class CapturePreferences {
    private typealias Key = AppSettings.Key
    private let defaults: UserDefaults

    /// Short confirmation sound for the instant path. Independent of
    /// `sound` because the two experiences have different expectations
    /// (the overlay is deliberate, the instant path should be quiet).
    var instantCaptureSound: Bool {
        didSet { defaults.set(instantCaptureSound, forKey: Key.instantCaptureSound) }
    }
    /// The transient ring at the pointer. Never intercepts input.
    var instantCaptureVisualCue: Bool {
        didSet { defaults.set(instantCaptureVisualCue, forKey: Key.instantCaptureVisualCue) }
    }
    /// Silently write a copy into `captureDirectory` in addition to the
    /// clipboard. Off by default: "instant" means pasteboard only.
    var instantCaptureAlsoSave: Bool {
        didSet { defaults.set(instantCaptureAlsoSave, forKey: Key.instantCaptureAlsoSave) }
    }

    // MARK: - 截图

    /// `png` or `jpg`.
    var format: String {
        didSet { defaults.set(format, forKey: Key.captureFormat) }
    }
    var saveAlsoCopy: Bool {
        didSet { defaults.set(saveAlsoCopy, forKey: Key.captureSaveAlsoCopy) }
    }

    var sound: Bool {
        didSet { defaults.set(sound, forKey: Key.captureSound) }
    }
    var cursor: Bool {
        didSet { defaults.set(cursor, forKey: Key.captureCursor) }
    }
    var showCrosshair: Bool {
        didSet { defaults.set(showCrosshair, forKey: Key.showCrosshair) }
    }
    /// 设置 → 截图 → 显示放大镜. On by default: seeing the pixels under the
    /// crosshair is the point of a snipping tool, and the magnifier steps
    /// aside once the selection is committed.
    var showLoupe: Bool {
        didSet { defaults.set(showLoupe, forKey: Key.showLoupe) }
    }
    var autoPrivacyScan: Bool {
        didSet { defaults.set(autoPrivacyScan, forKey: Key.autoPrivacyScan) }
    }

    // MARK: 截图输出：圆角 + 阴影（只作用于导出图）

    /// iShot's `needFilletOfnotSingleWindow`: round the exported screenshot.
    var cornerRadiusEnabled: Bool {
        didSet { defaults.set(cornerRadiusEnabled, forKey: Key.captureCornerRadiusEnabled) }
    }
    /// iShot's `sizeOfImageFillet`, in points. Not self-clamped inside
    /// `didSet` — assigning there would re-enter the observer; the read-side
    /// helpers below clamp instead.
    var cornerRadius: Double {
        didSet { defaults.set(cornerRadius, forKey: Key.captureCornerRadius) }
    }

    /// The radius the renderer actually uses, inside the UI's bounds.
    var exportCornerRadius: Double {
        min(max(cornerRadius, 0), AppSettings.maxExportCornerRadius)
    }
    /// iShot's `needShadowOfnotSingleWindow`: drop shadow on the exported image.
    var shadowEnabled: Bool {
        didSet { defaults.set(shadowEnabled, forKey: Key.captureShadowEnabled) }
    }
    /// iShot's `sizeOfShadow`, in points: pads the canvas and sets the blur.
    var shadowSize: Double {
        didSet { defaults.set(shadowSize, forKey: Key.captureShadowSize) }
    }
    var shadowStyle: ScreenshotShadowStyle {
        didSet { defaults.set(shadowStyle.rawValue, forKey: Key.captureShadowStyle) }
    }

    var exportShadowSize: Double {
        min(max(shadowSize, 0), AppSettings.maxExportShadowSize)
    }

    /// The decoration the next export should apply; empty when both toggles
    /// are off, which keeps the pre-existing (undecorated) output.
    var screenshotDecoration: ScreenshotDecoration {
        ScreenshotDecoration(
            cornerRadius: cornerRadiusEnabled ? CGFloat(exportCornerRadius) : 0,
            shadowSize: shadowEnabled ? CGFloat(exportShadowSize) : 0,
            shadowStyle: shadowEnabled ? shadowStyle : .light
        )
    }
    /// Delay before a timed screenshot fires, in whole seconds.
    var timeOfDelayScreenshots: Int {
        didSet { defaults.set(timeOfDelayScreenshots, forKey: Key.timeOfDelayScreenshots) }
    }
    /// Initial selection for the preset-size mode, in points.
    var presetCaptureWidth: Double {
        didSet { defaults.set(presetCaptureWidth, forKey: Key.presetCaptureWidth) }
    }
    var presetCaptureHeight: Double {
        didSet { defaults.set(presetCaptureHeight, forKey: Key.presetCaptureHeight) }
    }

    /// `region` / `window` / `fullScreen`. The capture page opens on this mode,
    /// and the 截图 menu follows it for its default action.
    var defaultCaptureMode: String {
        didSet {
            defaults.set(defaultCaptureMode, forKey: Key.defaultCaptureMode)
            NavigationDefaults.captureMode = defaultCaptureModeValue
        }
    }

    var defaultCaptureModeValue: CaptureMode {
        CaptureMode(rawValue: defaultCaptureMode) ?? .region
    }

    // MARK: - 滚图

    private static func storedScrollCaptureInterval(in defaults: UserDefaults) -> TimeInterval {
        let stored = defaults.double(forKey: Key.scrollCaptureInterval)
        // Older plists can contain a Float; match its precision for the segmented control.
        return AppSettings.scrollCaptureIntervals.first { Double(Float($0)) == stored } ?? stored
    }

    /// Seconds between checks when the page is still.
    var scrollCaptureInterval: Double {
        didSet { defaults.set(scrollCaptureInterval, forKey: Key.scrollCaptureInterval) }
    }
    /// Frame cap before the session finishes on its own.
    var scrollCaptureMaxFrames: Int {
        didSet { defaults.set(scrollCaptureMaxFrames, forKey: Key.scrollCaptureMaxFrames) }
    }
    /// The live progress card. Turning it off leaves the hotkey as the only way
    /// to finish; the defaults keep it on.
    var scrollCaptureShowsHUD: Bool {
        didSet { defaults.set(scrollCaptureShowsHUD, forKey: Key.scrollCaptureShowsHUD) }
    }

    /// Preserve fractional points until the target display snaps the preset to its pixels.
    var presetCaptureSize: CGSize {
        func dimension(_ value: Double) -> CGFloat {
            value.isFinite && value > 0 ? min(value, 10_000) : 1
        }
        return CGSize(width: dimension(presetCaptureWidth), height: dimension(presetCaptureHeight))
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        instantCaptureSound = defaults.bool(forKey: Key.instantCaptureSound)
        instantCaptureVisualCue = defaults.bool(forKey: Key.instantCaptureVisualCue)
        instantCaptureAlsoSave = defaults.bool(forKey: Key.instantCaptureAlsoSave)
        format = defaults.string(forKey: Key.captureFormat) ?? "png"
        saveAlsoCopy = defaults.bool(forKey: Key.captureSaveAlsoCopy)
        sound = defaults.bool(forKey: Key.captureSound)
        cursor = defaults.bool(forKey: Key.captureCursor)
        cornerRadiusEnabled = defaults.bool(forKey: Key.captureCornerRadiusEnabled)
        cornerRadius = defaults.double(forKey: Key.captureCornerRadius)
        shadowEnabled = defaults.bool(forKey: Key.captureShadowEnabled)
        shadowSize = defaults.double(forKey: Key.captureShadowSize)
        shadowStyle = defaults.string(forKey: Key.captureShadowStyle).flatMap(ScreenshotShadowStyle.init(rawValue:)) ?? .light
        showCrosshair = defaults.bool(forKey: Key.showCrosshair)
        showLoupe = defaults.bool(forKey: Key.showLoupe)
        autoPrivacyScan = AppSettings.preferenceBoolean(defaults.object(forKey: Key.autoPrivacyScan)) ?? false
        timeOfDelayScreenshots = defaults.integer(forKey: Key.timeOfDelayScreenshots)
        presetCaptureWidth = defaults.double(forKey: Key.presetCaptureWidth)
        presetCaptureHeight = defaults.double(forKey: Key.presetCaptureHeight)
        defaultCaptureMode = defaults.string(forKey: Key.defaultCaptureMode) ?? "region"
        scrollCaptureInterval = Self.storedScrollCaptureInterval(in: defaults)
        scrollCaptureMaxFrames = defaults.integer(forKey: Key.scrollCaptureMaxFrames)
        scrollCaptureShowsHUD = defaults.bool(forKey: Key.scrollCaptureShowsHUD)
    }

    func reload() {
        let stored = CapturePreferences(defaults: defaults)
        instantCaptureSound = stored.instantCaptureSound
        instantCaptureVisualCue = stored.instantCaptureVisualCue
        instantCaptureAlsoSave = stored.instantCaptureAlsoSave
        format = stored.format
        saveAlsoCopy = stored.saveAlsoCopy
        sound = stored.sound
        cursor = stored.cursor
        cornerRadiusEnabled = stored.cornerRadiusEnabled
        cornerRadius = stored.cornerRadius
        shadowEnabled = stored.shadowEnabled
        shadowSize = stored.shadowSize
        shadowStyle = stored.shadowStyle
        showCrosshair = stored.showCrosshair
        showLoupe = stored.showLoupe
        autoPrivacyScan = stored.autoPrivacyScan
        timeOfDelayScreenshots = stored.timeOfDelayScreenshots
        presetCaptureWidth = stored.presetCaptureWidth
        presetCaptureHeight = stored.presetCaptureHeight
        defaultCaptureMode = stored.defaultCaptureMode
        scrollCaptureInterval = stored.scrollCaptureInterval
        scrollCaptureMaxFrames = stored.scrollCaptureMaxFrames
        scrollCaptureShowsHUD = stored.scrollCaptureShowsHUD
    }
}
