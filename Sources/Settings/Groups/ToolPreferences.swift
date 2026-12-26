import Foundation
import Observation

@MainActor
@Observable
final class ToolPreferences {
    private typealias Key = AppSettings.Key
    private let defaults: UserDefaults

    // MARK: - 取色器 / 按键显示

    /// `hex` or `rgb`. HEX is the default copy format.
    var colorPickerFormat: String {
        didSet { defaults.set(colorPickerFormat, forKey: Key.colorPickerFormat) }
    }

    var colorPickFormat: ColorPickFormat {
        ColorPickFormat(rawValue: colorPickerFormat) ?? .hex
    }

    var keyDisplayEnabled: Bool {
        didSet { defaults.set(keyDisplayEnabled, forKey: Key.keyDisplayEnabled) }
    }

    // MARK: - 摄像头画中画

    /// Show the camera picture-in-picture while recording. The menu item can
    /// still toggle it manually at any time.
    var cameraOverlayEnabled: Bool {
        didSet { defaults.set(cameraOverlayEnabled, forKey: Key.cameraOverlayEnabled) }
    }
    /// `topLeft` / `topRight` / `bottomLeft` / `bottomRight`.
    var cameraOverlayPosition: String {
        didSet { defaults.set(cameraOverlayPosition, forKey: Key.cameraOverlayPosition) }
    }
    /// `small` / `medium` / `large`.
    var cameraOverlaySize: String {
        didSet { defaults.set(cameraOverlaySize, forKey: Key.cameraOverlaySize) }
    }

    var cameraOverlayPositionValue: CameraPosition {
        CameraPosition(rawValue: cameraOverlayPosition) ?? .bottomRight
    }

    var cameraOverlaySizeValue: CameraSize {
        CameraSize(rawValue: cameraOverlaySize) ?? .medium
    }
    /// `bottomCenter` or `bottomRight`.
    var keyDisplayPosition: String {
        didSet { defaults.set(keyDisplayPosition, forKey: Key.keyDisplayPosition) }
    }
    /// Seconds the shortcut stays on screen before fading out.
    var keyDisplayDuration: Double {
        didSet { defaults.set(keyDisplayDuration, forKey: Key.keyDisplayDuration) }
    }

    var keyDisplayPositionValue: KeyDisplayPosition {
        KeyDisplayPosition(rawValue: keyDisplayPosition) ?? .bottomCenter
    }

    // MARK: - OCR

    /// `zh+en` / `zh` / `en`. Applied to the next recognition request.
    var ocrLanguage: String {
        didSet {
            defaults.set(ocrLanguage, forKey: Key.ocrLanguage)
            TextRecognitionRuntime.languages = TextRecognition.languages(for: ocrLanguage)
        }
    }
    var ocrDetectBarcodes: Bool {
        didSet {
            defaults.set(ocrDetectBarcodes, forKey: Key.ocrDetectBarcodes)
            TextRecognitionRuntime.detectsBarcodes = ocrDetectBarcodes
        }
    }
    /// Copy the combined text and close instead of showing the result card.
    var ocrAutoCopy: Bool {
        didSet { defaults.set(ocrAutoCopy, forKey: Key.ocrAutoCopy) }
    }

    /// Most recent first, at most `recentPickedColorsLimit` entries.
    var recentPickedColors: [String] {
        didSet { defaults.set(recentPickedColors, forKey: Key.recentPickedColors) }
    }


    func recordPickedColor(_ hex: String) {
        var colors = recentPickedColors.filter { $0.uppercased() != hex.uppercased() }
        colors.insert(hex.uppercased(), at: 0)
        recentPickedColors = Array(colors.prefix(AppSettings.recentPickedColorsLimit))
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        colorPickerFormat = defaults.string(forKey: Key.colorPickerFormat) ?? "hex"
        cameraOverlayEnabled = defaults.bool(forKey: Key.cameraOverlayEnabled)
        cameraOverlayPosition = defaults.string(forKey: Key.cameraOverlayPosition) ?? "bottomRight"
        cameraOverlaySize = defaults.string(forKey: Key.cameraOverlaySize) ?? "medium"
        keyDisplayEnabled = defaults.bool(forKey: Key.keyDisplayEnabled)
        keyDisplayPosition = defaults.string(forKey: Key.keyDisplayPosition) ?? "bottomCenter"
        keyDisplayDuration = defaults.double(forKey: Key.keyDisplayDuration)
        ocrLanguage = defaults.string(forKey: Key.ocrLanguage) ?? "zh+en"
        ocrDetectBarcodes = defaults.bool(forKey: Key.ocrDetectBarcodes)
        ocrAutoCopy = defaults.bool(forKey: Key.ocrAutoCopy)
        recentPickedColors = defaults.stringArray(forKey: Key.recentPickedColors) ?? []
    }

    func reload() {
        let stored = ToolPreferences(defaults: defaults)
        colorPickerFormat = stored.colorPickerFormat
        cameraOverlayEnabled = stored.cameraOverlayEnabled
        cameraOverlayPosition = stored.cameraOverlayPosition
        cameraOverlaySize = stored.cameraOverlaySize
        keyDisplayEnabled = stored.keyDisplayEnabled
        keyDisplayPosition = stored.keyDisplayPosition
        keyDisplayDuration = stored.keyDisplayDuration
        ocrLanguage = stored.ocrLanguage
        ocrDetectBarcodes = stored.ocrDetectBarcodes
        ocrAutoCopy = stored.ocrAutoCopy
        recentPickedColors = stored.recentPickedColors
    }
}
