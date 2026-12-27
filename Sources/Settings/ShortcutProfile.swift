import Foundation

extension AppSettings {
    /// The visual editor, status menu and Carbon registration all use this profile.
    @MainActor
    struct GlobalShortcutFields {
        let id: HotKeyBindingID
        let action: HotKeyAction
        let factory: HotKeyConfiguration
        let storedKeys: (String, String)
        let enabled: KeyPath<AppSettings, Bool>?

        init(_ id: HotKeyBindingID, _ action: HotKeyAction, _ factory: HotKeyConfiguration,
             _ code: String, _ modifiers: String, enabled: KeyPath<AppSettings, Bool>? = nil) {
            self.id = id
            self.action = action
            self.factory = factory
            self.storedKeys = (code, modifiers)
            self.enabled = enabled
        }

        var keyCode: ReferenceWritableKeyPath<AppSettings, Int> { \AppSettings.[shortcut: storedKeys.0] }
        var modifiers: ReferenceWritableKeyPath<AppSettings, Int> { \AppSettings.[shortcut: storedKeys.1] }
    }

    static let globalShortcuts: [GlobalShortcutFields] = [
        .init(.openPanel, .openPanel, .default,
              Key.hotKeyKeyCode, Key.hotKeyModifiers, enabled: \.shortcuts.hotKeyEnabled),
        .init(.pin, .pinLastImage, .pinLastImage,
              Key.pinHotKeyKeyCode, Key.pinHotKeyModifiers, enabled: \.shortcuts.pinHotKeyEnabled),
        .init(.region, .screenshot, .screenshot,
              Key.screenshotHotKeyKeyCode, Key.screenshotHotKeyModifiers, enabled: \.shortcuts.screenshotHotKeyEnabled),
        .init(.ocr, .ocr, .ocr,
              Key.ocrHotKeyKeyCode, Key.ocrHotKeyModifiers, enabled: \.shortcuts.ocrHotKeyEnabled),
        .init(.scroll, .scroll, .scroll,
              Key.scrollHotKeyKeyCode, Key.scrollHotKeyModifiers, enabled: \.shortcuts.scrollHotKeyEnabled),
        .init(.record, .record, .record,
              Key.recordHotKeyKeyCode, Key.recordHotKeyModifiers, enabled: \.shortcuts.recordHotKeyEnabled),
        .init(.colorPicker, .colorPicker, .colorPicker,
              Key.colorPickerHotKeyKeyCode, Key.colorPickerHotKeyModifiers, enabled: \.shortcuts.colorPickerHotKeyEnabled),
        .init(.beautify, .beautify, .beautify,
              Key.beautifyHotKeyKeyCode, Key.beautifyHotKeyModifiers, enabled: \.shortcuts.beautifyHotKeyEnabled),
        .init(.instantWindow, .instantWindow, .instantWindow,
              Key.instantWindowHotKeyKeyCode, Key.instantWindowHotKeyModifiers, enabled: \.shortcuts.instantWindowHotKeyEnabled),
        .init(.instantFullScreen, .instantFullScreen, .instantFullScreen,
              Key.instantFullScreenHotKeyKeyCode, Key.instantFullScreenHotKeyModifiers, enabled: \.shortcuts.instantFullScreenHotKeyEnabled),
        .init(.window, .windowCapture, .windowCapture,
              Key.windowHotKeyKeyCode, Key.windowHotKeyModifiers, enabled: \.shortcuts.windowHotKeyEnabled),
        .init(.fullScreen, .fullScreenCapture, .fullScreenCapture,
              Key.fullScreenHotKeyKeyCode, Key.fullScreenHotKeyModifiers, enabled: \.shortcuts.fullScreenHotKeyEnabled),
        .init(.keyDisplay, .keyDisplay, .keyDisplay,
              Key.keyDisplayHotKeyKeyCode, Key.keyDisplayHotKeyModifiers, enabled: \.shortcuts.keyDisplayHotKeyEnabled),
        .init(.windowResize, .windowResize, .windowResize,
              Key.windowResizeHotKeyKeyCode, Key.windowResizeHotKeyModifiers),
        .init(.windowPlacement, .windowPlacement, .windowPlacement,
              Key.windowPlacementHotKeyKeyCode, Key.windowPlacementHotKeyModifiers),
        .init(.privacyScreen, .privacyScreen, .privacyScreen,
              Key.privacyScreenHotKeyKeyCode, Key.privacyScreenHotKeyModifiers),
        .init(.capturePreset, .capturePreset, .capturePreset,
              Key.capturePresetHotKeyKeyCode, Key.capturePresetHotKeyModifiers),
        .init(.delayCapture, .delayCapture, .delayCapture,
              Key.delayCaptureHotKeyKeyCode, Key.delayCaptureHotKeyModifiers),
        .init(.multiWindow, .multiWindowCapture, .multiWindowCapture,
              Key.multiWindowHotKeyKeyCode, Key.multiWindowHotKeyModifiers),
        .init(.camera, .cameraOverlay, .cameraOverlay,
              Key.cameraHotKeyKeyCode, Key.cameraHotKeyModifiers),
        .init(.openSettings, .openSettings, .openSettings,
              Key.openSettingsHotKeyKeyCode, Key.openSettingsHotKeyModifiers),
        .init(.pinClipboard, .pinClipboard, .pinClipboard,
              Key.pinClipboardHotKeyKeyCode, Key.pinClipboardHotKeyModifiers),
        .init(.togglePins, .togglePins, .togglePins,
              Key.togglePinsHotKeyKeyCode, Key.togglePinsHotKeyModifiers),
        .init(.openPins, .openPins, .openPins,
              Key.openPinsHotKeyKeyCode, Key.openPinsHotKeyModifiers),
    ]

    private static let shortcutsByID = Dictionary(uniqueKeysWithValues: globalShortcuts.map { ($0.id, $0) })

    static func globalShortcutFields(for id: HotKeyBindingID) -> GlobalShortcutFields? {
        shortcutsByID[id]
    }

    /// Out-of-range codes in an old or hand-edited preference must not wrap
    /// into another key or trap during UInt16 conversion in the keyboard layout.
    static func storedShortcuts(in defaults: UserDefaults) -> [String: Int] {
        var values: [String: Int] = [:]
        for fields in globalShortcuts {
            let (code, modifiers) = fields.storedKeys
            if let key = preferenceInteger(defaults.object(forKey: code)), UInt16(exactly: key) != nil,
               let mask = preferenceInteger(defaults.object(forKey: modifiers)), UInt32(exactly: mask) != nil {
                values[code] = key
                values[modifiers] = mask
            } else {
                values[code] = 0
                values[modifiers] = 0
            }
        }
        return values
    }

    private subscript(shortcut key: String) -> Int {
        get { shortcuts.values[key, default: 0] }
        set {
            shortcuts.values[key] = newValue
            defaults.set(newValue, forKey: key)
        }
    }

    func hotKeyState(_ id: HotKeyBindingID) -> (enabled: Bool, configuration: HotKeyConfiguration) {
        if let tool = id.annotationTool { return (true, annotationToolConfiguration(tool)) }
        guard let fields = Self.globalShortcutFields(for: id) else { return (false, .unbound) }
        let enabled = fields.enabled.map { self[keyPath: $0] } ?? true
        let (code, mask) = fields.storedKeys
        guard let key = UInt16(exactly: self[shortcut: code]),
              let modifiers = UInt32(exactly: self[shortcut: mask]) else { return (enabled, .unbound) }
        return (enabled, HotKeyConfiguration(keyCode: UInt32(key), modifiers: modifiers))
    }

    static func registeredConfiguration(enabled: Bool, _ configuration: HotKeyConfiguration) -> HotKeyConfiguration? {
        enabled && configuration.isBound ? configuration : nil
    }

    /// Removing the override also lets this action pick up later factory defaults.
    func restoreDefaultHotKey(_ id: HotKeyBindingID) {
        if let tool = id.annotationTool {
            shortcuts.annotationToolHotKeys.removeValue(forKey: tool.rawValue)
        } else if let fields = Self.globalShortcutFields(for: id) {
            shortcuts.values[fields.storedKeys.0] = Int(fields.factory.keyCode)
            shortcuts.values[fields.storedKeys.1] = Int(fields.factory.modifiers)
            defaults.removeObject(forKey: fields.storedKeys.0)
            defaults.removeObject(forKey: fields.storedKeys.1)
        }
    }

    func restoreDefaultHotKeys() {
        for id in HotKeyBindingID.allCases where id.isGlobal { restoreDefaultHotKey(id) }
        resetAnnotationToolHotKeys()
    }

    // MARK: - 标注工具快捷键（overlay-local）

    // Read the observable preferences so reordering or hiding tools also refreshes Settings.
    private var visibleAnnotationTools: [AnnotationTool] {
        let layout = AnnotationToolbarLayout.normalized(hiddenTools: annotation.hiddenTools, toolOrder: annotation.toolOrder)
        return layout.order.filter { !layout.hidden.contains($0) }
    }

    /// Keep hidden tools editable below the rows that mirror the toolbar.
    var annotationShortcutRows: [HotKeyBindingID] {
        let members = HotKeyGroup.annotationTools.members
        let visible = visibleAnnotationTools.compactMap { tool in members.first { $0.annotationTool == tool } }
        return visible + members.filter { !visible.contains($0) }
    }

    func defaultAnnotationToolConfiguration(_ tool: AnnotationTool) -> HotKeyConfiguration {
        .annotationTool(tool, in: visibleAnnotationTools)
    }

    func annotationToolConfiguration(_ tool: AnnotationTool) -> HotKeyConfiguration {
        annotationToolOverride(tool) ?? defaultAnnotationToolConfiguration(tool)
    }

    /// An explicit clear is an override too. Only a missing entry inherits a digit.
    private func annotationToolOverride(_ tool: AnnotationTool) -> HotKeyConfiguration? {
        if let entry = shortcuts.annotationToolHotKeys[tool.rawValue],
           let keyCode = entry["keyCode"].flatMap(UInt16.init(exactly:)),
           let modifiers = entry["modifiers"].flatMap(UInt32.init(exactly:)) {
            return HotKeyConfiguration(keyCode: UInt32(keyCode), modifiers: modifiers)
        }
        return nil
    }

    func setAnnotationToolConfiguration(
        _ configuration: HotKeyConfiguration,
        for tool: AnnotationTool
    ) {
        var updated = shortcuts.annotationToolHotKeys
        updated[tool.rawValue] = [
            "keyCode": Int(configuration.keyCode),
            "modifiers": Int(configuration.modifiers)
        ]
        shortcuts.annotationToolHotKeys = updated
    }

    /// Explicit bindings win, including a hidden tool assigned a visible tool’s digit.
    func annotationTool(matching configuration: HotKeyConfiguration, allowDefault: Bool = true) -> AnnotationTool? {
        guard configuration.isAnnotationShortcut else { return nil }
        if let custom = AnnotationTool.allCases.first(where: { annotationToolOverride($0) == configuration }) {
            return custom
        }
        guard allowDefault, let index = configuration.annotationDigitIndex,
              let tool = visibleAnnotationTools.dropFirst(index).first, annotationToolOverride(tool) == nil else {
            return nil
        }
        return tool
    }

    func resetAnnotationToolHotKeys() {
        shortcuts.annotationToolHotKeys = [:]
        defaults.removeObject(forKey: Key.annotationToolHotKeys)
    }

    /// Plist import sanitising: keep only known tools and the two integer
    /// fields, so a hand-edited / older backup cannot inject arbitrary values.
    static func normalizedAnnotationToolHotKeys(_ value: Any?) -> [String: [String: Int]] {
        guard let raw = value as? [String: Any] else { return [:] }
        var result: [String: [String: Int]] = [:]
        for tool in AnnotationTool.allCases {
            guard let entry = raw[tool.rawValue] as? [String: Any],
                  let keyCode = (entry["keyCode"] as? NSNumber)?.intValue,
                  let modifiers = (entry["modifiers"] as? NSNumber)?.intValue,
                  UInt16(exactly: keyCode) != nil, UInt32(exactly: modifiers) != nil else { continue }
            result[tool.rawValue] = ["keyCode": keyCode, "modifiers": modifiers]
        }
        return result
    }

    // Named projections used by feature-specific views and self-tests.
    var hotKeyConfiguration: HotKeyConfiguration { hotKeyState(.openPanel).configuration }
    var pinHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.pin).configuration }
    var screenshotHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.region).configuration }
    var ocrHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.ocr).configuration }
    var scrollHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.scroll).configuration }
    var recordHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.record).configuration }
    var colorPickerHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.colorPicker).configuration }
    var beautifyHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.beautify).configuration }
    var instantWindowHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.instantWindow).configuration }
    var instantFullScreenHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.instantFullScreen).configuration }
    var windowHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.window).configuration }
    var fullScreenHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.fullScreen).configuration }
    var keyDisplayHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.keyDisplay).configuration }
    var windowResizeHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.windowResize).configuration }
    var windowPlacementHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.windowPlacement).configuration }
    var privacyScreenHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.privacyScreen).configuration }
    var capturePresetHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.capturePreset).configuration }
    var delayCaptureHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.delayCapture).configuration }
    var multiWindowHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.multiWindow).configuration }
    var cameraHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.camera).configuration }
    var openSettingsHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.openSettings).configuration }
    var pinClipboardHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.pinClipboard).configuration }
    var togglePinsHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.togglePins).configuration }
    var openPinsHotKeyConfiguration: HotKeyConfiguration { hotKeyState(.openPins).configuration }
    var ocrHotKeyKeyCode: Int {
        get { self[shortcut: Key.ocrHotKeyKeyCode] }
        set { self[shortcut: Key.ocrHotKeyKeyCode] = newValue }
    }
    var ocrHotKeyModifiers: Int {
        get { self[shortcut: Key.ocrHotKeyModifiers] }
        set { self[shortcut: Key.ocrHotKeyModifiers] = newValue }
    }
    var instantFullScreenHotKeyKeyCode: Int {
        get { self[shortcut: Key.instantFullScreenHotKeyKeyCode] }
        set { self[shortcut: Key.instantFullScreenHotKeyKeyCode] = newValue }
    }
    var instantFullScreenHotKeyModifiers: Int {
        get { self[shortcut: Key.instantFullScreenHotKeyModifiers] }
        set { self[shortcut: Key.instantFullScreenHotKeyModifiers] = newValue }
    }
    var instantWindowHotKeyKeyCode: Int {
        get { self[shortcut: Key.instantWindowHotKeyKeyCode] }
        set { self[shortcut: Key.instantWindowHotKeyKeyCode] = newValue }
    }
    var instantWindowHotKeyModifiers: Int {
        get { self[shortcut: Key.instantWindowHotKeyModifiers] }
        set { self[shortcut: Key.instantWindowHotKeyModifiers] = newValue }
    }
    var recordHotKeyKeyCode: Int {
        get { self[shortcut: Key.recordHotKeyKeyCode] }
        set { self[shortcut: Key.recordHotKeyKeyCode] = newValue }
    }
    var recordHotKeyModifiers: Int {
        get { self[shortcut: Key.recordHotKeyModifiers] }
        set { self[shortcut: Key.recordHotKeyModifiers] = newValue }
    }
    var windowPlacementHotKeyKeyCode: Int {
        get { self[shortcut: Key.windowPlacementHotKeyKeyCode] }
        set { self[shortcut: Key.windowPlacementHotKeyKeyCode] = newValue }
    }
    var windowPlacementHotKeyModifiers: Int {
        get { self[shortcut: Key.windowPlacementHotKeyModifiers] }
        set { self[shortcut: Key.windowPlacementHotKeyModifiers] = newValue }
    }
    var windowResizeHotKeyKeyCode: Int {
        get { self[shortcut: Key.windowResizeHotKeyKeyCode] }
        set { self[shortcut: Key.windowResizeHotKeyKeyCode] = newValue }
    }
    var windowResizeHotKeyModifiers: Int {
        get { self[shortcut: Key.windowResizeHotKeyModifiers] }
        set { self[shortcut: Key.windowResizeHotKeyModifiers] = newValue }
    }
}
