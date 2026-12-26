import Foundation
import Observation

@MainActor
@Observable
final class AnnotationPreferences {
    private typealias Key = AppSettings.Key
    private let defaults: UserDefaults

    // MARK: - 标注

    /// `FF3B30`-style hex. Empty means "use each tool's built-in colour", which
    /// is the historical behaviour.
    var colorHex: String {
        didSet {
            defaults.set(colorHex, forKey: Key.annotationColorHex)
            applyAnnotationDefaults()
        }
    }
    /// 0 means "use each tool's built-in width".
    var lineWidth: Double {
        didSet {
            defaults.set(lineWidth, forKey: Key.annotationLineWidth)
            applyAnnotationDefaults()
        }
    }
    var fontSize: Double {
        didSet {
            defaults.set(fontSize, forKey: Key.annotationFontSize)
            applyAnnotationDefaults()
        }
    }
    /// `AnnotationTool.rawValue` strings hidden from the floating toolbar.
    var hiddenTools: [String] {
        didSet {
            defaults.set(hiddenTools, forKey: Key.annotationHiddenTools)
            applyAnnotationDefaults()
        }
    }
    /// Full toolbar order as `AnnotationTool.rawValue` strings; tools missing
    /// from the array are appended in their built-in order.
    var toolOrder: [String] {
        didSet {
            defaults.set(toolOrder, forKey: Key.annotationToolOrder)
            applyAnnotationDefaults()
        }
    }

    /// Push the annotation defaults into the live renderer. The five annotation
    /// keys act as one group, so every `didSet` calls this.
    func applyAnnotationDefaults() {
        AnnotationDefaults.apply(
            colorHex: colorHex,
            lineWidth: lineWidth,
            fontSize: fontSize,
            hiddenTools: hiddenTools,
            toolOrder: toolOrder
        )
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        colorHex = defaults.string(forKey: Key.annotationColorHex) ?? ""
        lineWidth = defaults.double(forKey: Key.annotationLineWidth)
        fontSize = defaults.double(forKey: Key.annotationFontSize)
        hiddenTools = defaults.stringArray(forKey: Key.annotationHiddenTools) ?? []
        toolOrder = defaults.stringArray(forKey: Key.annotationToolOrder) ?? []
    }

    func reload() {
        let stored = AnnotationPreferences(defaults: defaults)
        colorHex = stored.colorHex
        lineWidth = stored.lineWidth
        fontSize = stored.fontSize
        hiddenTools = stored.hiddenTools
        toolOrder = stored.toolOrder
    }
}
