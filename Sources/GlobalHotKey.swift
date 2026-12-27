import AppKit
import Carbon.HIToolbox
import Foundation

/// Undo and redo take precedence over custom annotation tools. Match the
/// character in the active layout, not the physical position of the US Z key.
enum AnnotationHistoryShortcut: String {
    case undo = "撤销"
    case redo = "重做"

    init?(event: NSEvent) {
        self.init(modifiers: KeyCodeFormatter.carbonModifiers(from: event.modifierFlags),
                  key: event.charactersIgnoringModifiers)
    }

    init?(modifiers: UInt32, key: String?) {
        guard modifiers & UInt32(cmdKey) != 0, key?.lowercased() == "z" else { return nil }
        self = modifiers & UInt32(shiftKey) == 0 ? .undo : .redo
    }
}

/// A global shortcut: Carbon virtual key code + Carbon modifier mask.
struct HotKeyConfiguration: Hashable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32

    /// Factory shortcuts for capture, tools, and the clipboard panel.
    static let `default` = HotKeyConfiguration(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(cmdKey))
    static let pinLastImage = HotKeyConfiguration(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(cmdKey | shiftKey))
    static let screenshot = option(kVK_ANSI_A)
    static let windowCapture = option(kVK_ANSI_S)
    static let capturePreset = option(kVK_ANSI_D)
    static let fullScreenCapture = option(kVK_ANSI_F)
    static let scroll = option(kVK_ANSI_Z)
    static let instantWindow = option(kVK_ANSI_X)
    static let instantFullScreen = option(kVK_ANSI_C)
    static let beautify = option(kVK_ANSI_V)
    static let record = option(kVK_ANSI_Q)
    static let ocr = option(kVK_ANSI_W)
    static let colorPicker = option(kVK_ANSI_E)
    static let keyDisplay = option(kVK_ANSI_R)
    static let cameraOverlay = option(kVK_ANSI_T)
    static let windowResize = HotKeyConfiguration(keyCode: UInt32(kVK_ANSI_O), modifiers: UInt32(cmdKey))
    static let controlOnly = HotKeyConfiguration(keyCode: UInt32(kVK_Control), modifiers: UInt32(controlKey))
    static let windowPlacement = controlOnly
    static let privacyScreen = option(kVK_ANSI_P)

    var isControlOnly: Bool { self == .controlOnly }

    static let delayCapture = HotKeyConfiguration.unbound
    static let multiWindowCapture = HotKeyConfiguration.unbound
    static let pinClipboard = HotKeyConfiguration.unbound
    static let togglePins = HotKeyConfiguration.unbound
    static let openPins = HotKeyConfiguration.unbound
    static let openSettings = HotKeyConfiguration.unbound

    private static func option(_ code: Int) -> Self {
        Self(keyCode: UInt32(code), modifiers: UInt32(optionKey))
    }

    static func annotationTool(_ tool: AnnotationTool) -> Self {
        let code = switch tool {
        case .move: kVK_ANSI_1
        case .arrow: kVK_ANSI_2
        case .rectangle: kVK_ANSI_3
        case .ellipse: kVK_ANSI_4
        case .line: kVK_ANSI_5
        case .pencil: kVK_ANSI_6
        case .highlighter: kVK_ANSI_7
        case .mosaic: kVK_ANSI_8
        case .text: kVK_ANSI_9
        case .note: kVK_ANSI_0
        case .counter: kVK_ANSI_Minus
        case .sticker: kVK_ANSI_Equal
        }
        return Self(keyCode: UInt32(code), modifiers: UInt32(cmdKey))
    }

    /// Top-row keys in toolbar order, with 0 following 9.
    var annotationDigitIndex: Int? {
        guard modifiers == 0 else { return nil }
        return [
            kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
            kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0
        ].firstIndex(of: Int(keyCode))
    }

    var isAnnotationShortcut: Bool { annotationDigitIndex != nil || KeyCodeFormatter.isUsableGlobalHotKey(modifiers) }

    /// Resolve the displayed character and its reservation from the same layout.
    func label(using keySymbol: (UInt32) -> String = KeyCodeFormatter.keySymbol)
        -> (text: String, history: AnnotationHistoryShortcut?) {
        if isControlOnly { return ("⌃ Control", nil) }
        let symbol = keySymbol(keyCode)
        return (KeyCodeFormatter.modifierSymbols(modifiers) + symbol,
                AnnotationHistoryShortcut(modifiers: modifiers, key: symbol))
    }

    /// No shortcut. `modifiers == 0` is the wire form: every usable global
    /// hotkey needs at least one of ⌘ / ⌥ / ⌃, so a zero mask can never be a
    /// real binding (key code 0 alone is just the A key).
    static let unbound = HotKeyConfiguration(keyCode: 0, modifiers: 0)

    /// `false` for the grey 「快捷键」 placeholder in the recorder.
    var isBound: Bool { modifiers != 0 }

    var displayString: String {
        label().text
    }
}

/// The shortcuts the app can own. Raw values feed the Carbon hot key id.
enum HotKeyAction: UInt32, CaseIterable {
    case openPanel = 1
    case pinLastImage = 2
    case screenshot = 3
    case ocr = 4
    case scroll = 5
    case record = 6
    case colorPicker = 7
    case beautify = 8
    case instantWindow = 9
    case instantFullScreen = 10
    case windowCapture = 11
    case fullScreenCapture = 12
    case keyDisplay = 13
    case capturePreset = 14
    case delayCapture = 15
    case multiWindowCapture = 16
    case cameraOverlay = 17
    case openSettings = 18
    /// Not a user binding. Bare Escape, registered only while a scrolling
    /// capture has handed the keyboard to the page (see `registerScrollCommands`).
    case scrollEscape = 19
    /// Not a user binding. Return, registered only while a scrolling capture
    /// has handed the keyboard to the page, so the finished long image can be
    /// confirmed without reaching for the viewfinder's 完成 button.
    case scrollReturn = 20
    case scrollSpace = 21
    case scrollOCR = 22
    case scrollEnter = 23
    case pinClipboard = 24
    case togglePins = 25
    case openPins = 26
    case windowResize = 27
    case windowPlacement = 28
    /// Temporary, like the scroll commands. Only active while recording or paused.
    case recordingReturn = 29
    case recordingEnter = 30
    case privacyScreen = 31
}

/// Every row that owns a configurable shortcut, in the order the
/// 系统 → 快捷键 page draws it.
///
/// The twelve annotation tools are **overlay-local**: the capture overlay
/// matches their combination inside its own `keyDown`, so they never reach
/// Carbon and can never steal a key from another app. Every other row is a
/// real global hotkey and is registered by `AppDelegate`.
enum HotKeyBindingID: String, CaseIterable, Identifiable, Sendable {
    // 标注工具 — twelve tools, matched by the capture overlay.
    case toolMove
    case toolArrow
    case toolRectangle
    case toolEllipse
    case toolLine
    case toolPencil
    case toolHighlighter
    case toolMosaic
    case toolText
    case toolNote
    case toolCounter
    case toolSticker

    // 截图
    case region
    case window
    case capturePreset
    case fullScreen
    case scroll
    case instantWindow
    case instantFullScreen
    case beautify

    // 工具
    case record
    case ocr
    case colorPicker
    case keyDisplay
    case windowResize
    case windowPlacement
    case privacyScreen

    // 应用
    case openPanel
    case pin
    case pinClipboard
    case togglePins
    case openPins
    case delayCapture
    case multiWindow
    case camera
    case openSettings

    var id: String { rawValue }

    /// The annotation tool this row selects, or `nil` for a global action.
    var annotationTool: AnnotationTool? {
        switch self {
        case .toolMove: .move
        case .toolArrow: .arrow
        case .toolRectangle: .rectangle
        case .toolEllipse: .ellipse
        case .toolLine: .line
        case .toolPencil: .pencil
        case .toolHighlighter: .highlighter
        case .toolMosaic: .mosaic
        case .toolText: .text
        case .toolNote: .note
        case .toolCounter: .counter
        case .toolSticker: .sticker
        default: nil
        }
    }

    /// `false` for the overlay-local rows: no Carbon registration at all.
    var isGlobal: Bool { annotationTool == nil }

    var title: String {
        switch self {
        case .toolMove: "移动"
        case .toolArrow: "箭头"
        case .toolRectangle: "矩形"
        case .toolEllipse: "椭圆"
        case .toolLine: "直线"
        case .toolPencil: "铅笔"
        case .toolHighlighter: "高亮"
        case .toolMosaic: "马赛克"
        case .toolText: "文字"
        case .toolNote: "步骤标注"
        case .toolCounter: "序号"
        case .toolSticker: "贴纸"
        case .region: "区域截图"
        case .window: "窗口截图"
        case .fullScreen: "全屏截图"
        case .instantWindow: "即时窗口"
        case .instantFullScreen: "即时全屏"
        case .scroll: "长截图"
        case .beautify: "套壳·美化"
        case .ocr: "OCR"
        case .colorPicker: "取色"
        case .keyDisplay: "按键显示"
        case .windowResize: "调整窗口"
        case .windowPlacement: "快捷放置窗口"
        case .privacyScreen: "隐私屏保"
        case .record: "录屏"
        case .openPanel: "打开面板"
        case .pin: "钉图"
        case .pinClipboard: "贴剪贴板图片"
        case .togglePins: "显示或隐藏所有钉图"
        case .openPins: "打开钉图库"
        case .capturePreset: "固定大小截图"
        case .delayCapture: "延时截图"
        case .multiWindow: "多窗口截图"
        case .camera: "摄像头画中画"
        case .openSettings: "打开设置"
        }
    }

    var symbol: String {
        switch self {
        case .toolMove: "hand.raised"
        case .toolArrow: "arrow.up.right"
        case .toolRectangle: "rectangle"
        case .toolEllipse: "circle"
        case .toolLine: "line.diagonal"
        case .toolPencil: "scribble"
        case .toolHighlighter: "highlighter"
        case .toolMosaic: "squareshape.split.2x2"
        case .toolText: "text.cursor"
        case .toolNote: "note.text"
        case .toolCounter: "number.circle"
        case .toolSticker: "theatermasks"
        case .region: "rectangle.dashed"
        case .window: "macwindow"
        case .fullScreen: "rectangle.inset.filled"
        case .instantWindow: "macwindow.on.rectangle"
        case .instantFullScreen: "bolt.fill"
        case .scroll: "arrow.up.and.down.text.horizontal"
        case .beautify: "sparkles.rectangle.stack"
        case .ocr: "text.viewfinder"
        case .colorPicker: "eyedropper"
        case .keyDisplay: "keyboard"
        case .windowResize: "arrow.up.left.and.arrow.down.right"
        case .windowPlacement: "rectangle.split.2x2"
        case .privacyScreen: "lock.display"
        case .record: "record.circle"
        case .openPanel: "doc.on.clipboard"
        case .pin: "pin.fill"
        case .pinClipboard: "clipboard"
        case .togglePins: "eye"
        case .openPins: "photo.stack"
        case .capturePreset: "aspectratio"
        case .delayCapture: "timer"
        case .multiWindow: "rectangle.on.rectangle"
        case .camera: "video"
        case .openSettings: "gearshape"
        }
    }

    var detail: String {
        switch self {
        case .toolMove: "拖动选区 / 标注"
        case .toolArrow: "画箭头"
        case .toolRectangle: "画矩形"
        case .toolEllipse: "画椭圆"
        case .toolLine: "画直线"
        case .toolPencil: "自由绘制"
        case .toolHighlighter: "荧光笔高亮"
        case .toolMosaic: "马赛克遮挡"
        case .toolText: "点击输入文字"
        case .toolNote: "点击添加步骤标注"
        case .toolCounter: "点击放置序号"
        case .toolSticker: "选择表情贴纸"
        case .region: "拖拽框选区域"
        case .window: "悬停高亮，单击确认窗口"
        case .fullScreen: "直接截取鼠标所在屏幕"
        case .instantWindow: "无覆盖层，直接截光标下的窗口"
        case .instantFullScreen: "无覆盖层，直接截整屏"
        case .scroll: "滚动页面自动拼接成长图"
        case .beautify: "框选后调留白、圆角、阴影"
        case .ocr: "框选后直接识别文字"
        case .colorPicker: "放大镜取色并复制"
        case .keyDisplay: "在屏幕上显示按下的组合键"
        case .windowResize: "输入长和宽，调整当前窗口"
        case .windowPlacement: "按住快捷键，移动指针选择位置，松开放置窗口"
        case .privacyScreen: "用壁纸遮挡所有屏幕，再按一次退出"
        case .record: "开始 / 停止整屏录制"
        case .openPanel: "打开剪贴板历史面板"
        case .pin: "不用打开面板，直接钉住最近一张图片"
        case .pinClipboard: "将当前剪贴板中的图片钉到屏幕上"
        case .togglePins: "切换所有钉图的可见状态"
        case .openPins: "查看已保存的钉图"
        case .capturePreset: "按预设的宽 × 高截取"
        case .delayCapture: "倒计时后截取鼠标所在屏幕"
        case .multiWindow: "连续点选多个窗口，合成一张图"
        case .camera: "显示 / 隐藏摄像头画中画"
        case .openSettings: "打开设置窗口"
        }
    }
}

/// The four blocks the 快捷键 page is divided into.
///
/// The order here is the order the page draws, and together the blocks cover
/// `HotKeyBindingID.allCases` exactly once (the self test pins that).
enum HotKeyGroup: String, CaseIterable, Identifiable, Sendable {
    case annotationTools
    case capture
    case tools
    case application

    var id: String { rawValue }

    var title: String {
        switch self {
        case .annotationTools: "标注工具"
        case .capture: "截图"
        case .tools: "工具"
        case .application: "应用"
        }
    }

    var symbol: String {
        switch self {
        case .annotationTools: "pencil.tip"
        case .capture: "camera.viewfinder"
        case .tools: "wrench.and.screwdriver"
        case .application: "app.badge"
        }
    }

    var members: [HotKeyBindingID] {
        switch self {
        case .annotationTools:
            [
                .toolMove, .toolArrow, .toolRectangle, .toolEllipse,
                .toolLine, .toolPencil, .toolHighlighter, .toolMosaic,
                .toolText, .toolNote, .toolCounter, .toolSticker
            ]
        case .capture:
            [
                .region, .window, .capturePreset, .fullScreen,
                .scroll, .instantWindow, .instantFullScreen, .beautify
            ]
        case .tools: [.record, .ocr, .colorPicker, .keyDisplay, .windowResize, .windowPlacement, .privacyScreen]
        case .application:
            [.openPanel, .pin, .pinClipboard, .togglePins, .openPins, .delayCapture, .multiWindow, .camera, .openSettings]
        }
    }

    /// The group that owns `id`.
    static func group(of id: HotKeyBindingID) -> HotKeyGroup {
        allCases.first { $0.members.contains(id) } ?? .application
    }
}

/// One row's current binding, as the conflict detector sees it.
struct HotKeyBinding: Identifiable, Equatable {
    let id: String
    let title: String
    let configuration: HotKeyConfiguration
    let isEnabled: Bool

    /// Only an enabled, actually-bound row can collide: an unbound row has no
    /// key to press, and a disabled feature is never registered.
    var isActive: Bool {
        guard isEnabled else { return false }
        return HotKeyBindingID(rawValue: id)?.annotationTool == nil ? configuration.isBound : configuration.isAnnotationShortcut
    }
}

/// Resolves the message shown by an individual shortcut recorder.
enum HotKeyConflicts {
    static func warning(
        for id: HotKeyBindingID,
        among bindings: [HotKeyBinding],
        registrationErrors: [HotKeyConfiguration: String],
        keySymbol: (UInt32) -> String = KeyCodeFormatter.keySymbol
    ) -> String? {
        guard let binding = bindings.first(where: { $0.id == id.rawValue }), binding.isActive else { return nil }
        let config = binding.configuration
        if id.annotationTool != nil, let action = config.label(using: keySymbol).history {
            return "此快捷键已用于「\(action.rawValue)」，请重新录制"
        }
        if let duplicate = duplicateLabel(for: id.rawValue, among: bindings) { return duplicate }
        return id.isGlobal ? registrationErrors[config] : nil
    }

    /// The label of the first *other* active row that uses the same combo.
    static func duplicateLabel(for id: String, among bindings: [HotKeyBinding]) -> String? {
        guard let binding = bindings.first(where: { $0.id == id }), binding.isActive else {
            return nil
        }
        guard let other = bindings.first(where: {
            $0.id != id && $0.isActive && $0.configuration == binding.configuration
        }) else { return nil }
        return "与「\(other.title)」重复"
    }

    static func conflictingIDs(in bindings: [HotKeyBinding]) -> Set<String> {
        let active = bindings.filter(\.isActive)
        var result: Set<String> = []
        for binding in active where active.contains(where: {
            $0.id != binding.id && $0.configuration == binding.configuration
        }) {
            result.insert(binding.id)
        }
        return result
    }
}

/// Nonisolated constant so the C event callback can compare against it.
private enum HotKeyIdentity {
    static let signature: OSType = 0x484D4342  // 'HMCB'
}

/// Rebinding or disabling a held shortcut cancels the gesture without committing it.
@MainActor
final class HeldHotKey {
    let registrationID: UInt32
    private let onPress: () -> Void
    private let onRelease: () -> Void
    private let onCancel: () -> Void
    private var isDown = false

    init(registrationID: UInt32, onPress: @escaping () -> Void,
         onRelease: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.registrationID = registrationID
        self.onPress = onPress
        self.onRelease = onRelease
        self.onCancel = onCancel
    }

    func receive(pressed: Bool) {
        guard isDown != pressed else { return }
        isDown = pressed
        if pressed { onPress() } else { onRelease() }
    }

    func cancel() {
        guard isDown else { return }
        isDown = false
        onCancel()
    }
}

/// Registers keyboard combinations through Carbon and the Control-only placement
/// gesture through its passive modifier monitor.
/// Carbon combinations remain available independently of Accessibility permission.
@MainActor
final class GlobalHotKeyCenter {
    static let shared = GlobalHotKeyCenter()

    private var references: [HotKeyAction: EventHotKeyRef] = [:]
    private var handlers: [HotKeyAction: () -> Void] = [:]
    private var heldHandlers: [HotKeyAction: HeldHotKey] = [:]
    // A queued release from a retired binding must never finish the next registration.
    private var nextHeldID: UInt32 = 0x8000_0000
    private var eventHandlerRef: EventHandlerRef?
    private var controlMonitor: WindowPlacementControlMonitor?
    // User bindings only. Bare, temporary capture commands keep their handlers.
    private var bindings: [UInt32: HotKeyConfiguration] = [:]
    private var shortcutRecorder: ((HotKeyConfiguration) -> Void)?
    private var privacyScreenActive = false
    private(set) var lastErrors: [HotKeyAction: String] = [:]

    private init() {}

    /// Register (or replace) the shortcut for one action.
    /// Returns `false` when the combo is already taken by someone else.
    @discardableResult
    func set(
        _ action: HotKeyAction,
        configuration: HotKeyConfiguration?,
        onRelease: (() -> Void)? = nil,
        onCancel: @escaping () -> Void = {},
        handler: @escaping () -> Void
    ) -> Bool {
        unregister(action)
        installEventHandlerIfNeeded()

        guard let configuration, configuration.isBound else {
            handlers[action] = nil
            lastErrors[action] = nil
            return true
        }

        var registrationID = action.rawValue
        if onRelease != nil {
            registrationID = nextHeldID
            nextHeldID = (nextHeldID &+ 1) | 0x8000_0000
        }
        if configuration.isControlOnly {
            guard action == .windowPlacement, let onRelease else {
                lastErrors[action] = "单独按住 Control 仅用于快捷放置窗口。"
                return false
            }
            let held = HeldHotKey(registrationID: registrationID, onPress: handler,
                                  onRelease: onRelease, onCancel: onCancel)
            let monitor = WindowPlacementControlMonitor(held: held)
            guard monitor.start() else {
                lastErrors[action] = AXIsProcessTrusted()
                    ? "系统未能监听 Control。请检查输入监控权限，再返回 Unseen 重试。"
                    : "快捷放置需要辅助功能权限。请授权后返回 Unseen。"
                return false
            }
            if shortcutRecorder != nil || privacyScreenActive { monitor.setRecording(true) }
            heldHandlers[action] = held
            controlMonitor = monitor
            lastErrors[action] = nil
            return true
        }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            configuration.keyCode,
            configuration.modifiers,
            EventHotKeyID(signature: HotKeyIdentity.signature, id: registrationID),
            GetApplicationEventTarget(),
            0,
            &reference
        )

        guard status == noErr, let reference else {
            lastErrors[action] = "无法注册 \(configuration.displayString)（错误码 \(status)），可能已被其他 App 占用。"
            handlers[action] = nil
            return false
        }

        references[action] = reference
        bind(action, id: registrationID, configuration: configuration, onRelease: onRelease,
             onCancel: onCancel, handler: handler)
        lastErrors[action] = nil
        DebugLog.log("registered \(action) hotkey as \(configuration.displayString)")
        return true
    }

    private func bind(_ action: HotKeyAction, id registrationID: UInt32, configuration: HotKeyConfiguration,
                      onRelease: (() -> Void)?, onCancel: @escaping () -> Void, handler: @escaping () -> Void) {
        bindings[registrationID] = configuration
        if let onRelease {
            heldHandlers[action] = HeldHotKey(registrationID: registrationID, onPress: handler,
                                              onRelease: onRelease, onCancel: onCancel)
        } else {
            handlers[action] = handler
        }
    }

    func setShortcutRecorder(_ recorder: ((HotKeyConfiguration) -> Void)?) {
        shortcutRecorder = recorder
        controlMonitor?.setRecording(recorder != nil || privacyScreenActive)
    }

    func setPrivacyScreenActive(_ active: Bool) {
        privacyScreenActive = active
        if active { heldHandlers.values.forEach { $0.cancel() } }
        controlMonitor?.setRecording(active || shortcutRecorder != nil)
    }

    func unregister(_ action: HotKeyAction) {
        bindings[heldHandlers[action]?.registrationID ?? action.rawValue] = nil
        if action == .windowPlacement {
            controlMonitor?.stop()
            controlMonitor = nil
        }
        if let reference = references.removeValue(forKey: action) {
            UnregisterEventHotKey(reference)
        }
        handlers[action] = nil
        heldHandlers.removeValue(forKey: action)?.cancel()
    }

    /// The page owns keyboard focus until the scroll editor takes it back.
    func registerScrollCommands(_ handler: @escaping (UInt16) -> Void) -> Set<HotKeyAction> {
        registerCaptureCommands([
            (.scrollEscape, kVK_Escape), (.scrollReturn, kVK_Return),
            (.scrollEnter, kVK_ANSI_KeypadEnter), (.scrollSpace, kVK_Space), (.scrollOCR, kVK_ANSI_O)
        ], handler: handler)
    }

    private static let recordingStopKeys: [(action: HotKeyAction, key: Int)] = [
        (.recordingReturn, kVK_Return), (.recordingEnter, kVK_ANSI_KeypadEnter)
    ]

    static func matchesRecordingStop(_ event: NSEvent) -> Bool {
        !event.isARepeat && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            && recordingStopKeys.contains { $0.key == Int(event.keyCode) }
    }

    func registerRecordingStop(_ stop: @escaping () -> Void) {
        _ = registerCaptureCommands(Self.recordingStopKeys) { _ in stop() }
    }

    func unregisterRecordingStop() {
        for binding in Self.recordingStopKeys { unregister(binding.action) }
    }

    /// Click-through overlays can lose keyboard focus to another app. Use
    /// Carbon for these session-only keys, bypassing the user binding's
    /// zero-modifier "unbound" convention.
    private func registerCaptureCommands(
        _ bindings: [(HotKeyAction, Int)], handler: @escaping (UInt16) -> Void
    ) -> Set<HotKeyAction> {
        installEventHandlerIfNeeded()
        var registered = Set<HotKeyAction>()
        for (action, key) in bindings {
            unregister(action)
            let id = EventHotKeyID(signature: HotKeyIdentity.signature, id: action.rawValue)
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key), 0, id, GetApplicationEventTarget(), 0, &reference)
            guard status == noErr, let reference else {
                DebugLog.log("capture: unable to register \(action) key \(key): \(status)")
                continue
            }
            references[action] = reference
            handlers[action] = { handler(UInt16(key)) }
            registered.insert(action)
        }
        return registered
    }

    // Isolated fixture for the same dispatch path as Carbon, without registration.
    static func forTesting(_ action: HotKeyAction, configuration: HotKeyConfiguration,
                           onRelease: (() -> Void)? = nil, handler: @escaping () -> Void) -> GlobalHotKeyCenter {
        let center = GlobalHotKeyCenter()
        let id = onRelease == nil ? action.rawValue : center.nextHeldID
        center.bind(action, id: id, configuration: configuration, onRelease: onRelease,
                    onCancel: {}, handler: handler)
        return center
    }

    private func fire(id: UInt32, pressed: Bool) {
        // Also discard Carbon commands queued immediately before the shield.
        guard !privacyScreenActive else { return }
        // Carbon consumes the press before the recorder's local event monitor.
        if pressed, let shortcutRecorder, let binding = bindings[id] {
            shortcutRecorder(binding)
            return
        }
        if let action = HotKeyAction(rawValue: id) {
            if pressed { handlers[action]?() }
        } else {
            heldHandlers.values.first { $0.registrationID == id }?.receive(pressed: pressed)
        }
    }

    /// Test/support hook: invoke a registered handler as if its Carbon hotkey
    /// fired. Used by the `UNSEEN_FIRE_HOTKEY` probe so an automated check can
    /// drive a real code path (e.g. open the panel) without synthesising
    /// keyboard events, which needs Accessibility permission of its own.
    func fireForTesting(_ action: HotKeyAction, pressed: Bool = true) -> Bool {
        guard handlers[action] != nil || heldHandlers[action] != nil else { return false }
        fire(id: heldHandlers[action]?.registrationID ?? action.rawValue, pressed: pressed)
        return true
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var specifications = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                guard let event else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &identifier
                )
                guard status == noErr, identifier.signature == HotKeyIdentity.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                let id = identifier.id
                if !pressed && HotKeyAction(rawValue: id) != nil { return OSStatus(eventNotHandledErr) }
                // Carbon delivers hot key events on the main run loop.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { GlobalHotKeyCenter.shared.fire(id: id, pressed: pressed) }
                }
                return noErr
            },
            specifications.count,
            &specifications,
            nil,
            &eventHandlerRef
        )
    }

    // MARK: - Testing hook

    /// Posts the same Carbon event the window server would send, so the handler
    /// chain can be verified without actually pressing keys.
    static func postSyntheticHotKeyForDebugging(_ action: HotKeyAction = .openPanel) {
        var event: EventRef?
        guard CreateEvent(
            nil,
            OSType(kEventClassKeyboard),
            UInt32(kEventHotKeyPressed),
            GetCurrentEventTime(),
            EventAttributes(kEventAttributeNone),
            &event
        ) == noErr, let event else { return }

        let id = shared.heldHandlers[action]?.registrationID ?? action.rawValue
        var identifier = EventHotKeyID(signature: HotKeyIdentity.signature, id: id)
        SetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            MemoryLayout<EventHotKeyID>.size,
            &identifier
        )
        SendEventToEventTarget(event, GetApplicationEventTarget())
        ReleaseEvent(event)
    }
}
