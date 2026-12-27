import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A Control chord can also be recorded here. Commit Control alone only when
/// its release closes a press that no other key or mouse button interrupted.
struct ControlShortcutRecording {
    private enum Phase {
        case idle, pressed(UInt16), chord
    }
    private var phase = Phase.idle
    private var keysDown = Set<UInt16>()

    /// Track only keys delivered to this interaction. A held key may repeat
    /// with new modifiers, but only a fresh press can start a shortcut.
    @discardableResult
    mutating func keyChanged(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyDown: keysDown.insert(event.keyCode)
        case .keyUp: keysDown.remove(event.keyCode)
        default: return false
        }
        interrupt()
        return event.type == .keyDown && !event.isARepeat
    }

    mutating func releasedAlone(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        let held = flags.intersection([.control, .shift, .option, .command, .function])
        if held.contains(.control) {
            // AppKit reports .control until both keys are up. An intervening
            // modifier change must never rearm a tap on the first release.
            let isControl = keyCode == kVK_Control || keyCode == kVK_RightControl
            if case .idle = phase, isControl, held == .control, keysDown.isEmpty {
                phase = .pressed(keyCode)
            } else {
                phase = .chord
            }
            return false
        }

        defer { phase = .idle }
        guard case .pressed(let down) = phase else { return false }
        return held.isEmpty && keyCode == down
    }

    mutating func interrupt() { phase = .idle }
    mutating func reset() { self = Self() }
}

/// Click-to-record control for a global hotkey.
///
/// This is the one shortcut slot the whole settings area uses. It has four
/// states:
///
/// * **unbound** — grey 「快捷键」 placeholder; clicking starts recording.
/// * **bound** — the combination in the accent colour (`⌃⌥⌘A`).
/// * **recording** — an accent-filled 「按下快捷键…」 prompt.
/// * **conflict** — red border, red symbols and a warning glyph, because two
///   enabled actions share the same combination.
///
/// The slot is one plain capsule in every state: no inner divider, no trailing
/// glyph. A visible `×` segment lived here between 4336e51 and this change, and
/// the owner asked for the original single-label shape back — it read as an
/// error cross next to the combination.
///
/// Clearing therefore stays keyboard / menu only: Delete (or Forward Delete)
/// while recording, and 清除快捷键 in the slot's context menu. The 快捷键 page
/// prints that in one line under the last card, so the path is still discoverable
/// without a permanent control on every row.
///
/// Recording uses local events plus Unseen's existing Carbon shortcuts.
struct HotKeyRecorderView: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var keyCode: Int
    @Binding var modifiers: Int
    /// What the “默认” button restores for this action.
    var defaultConfiguration: HotKeyConfiguration = .default
    /// e.g. "与「钉图」重复"; non-nil paints the slot as a conflict.
    var conflictLabel: String? = nil
    /// Invalidate the displayed character even when the binding and warning
    /// are unchanged. Keep the existing recorder and its monitor alive.
    var layoutRevision = 0
    /// The owning feature switch. Off dims the slot but keeps it editable.
    var isEnabled: Bool = true
    /// The 快捷键 page keeps 默认 in a cell of its own, so its rows carry only
    /// the slot. Every other surface keeps the paired button.
    var showsDefaultButton: Bool = true
    var isAnnotationTool: Bool = false
    var allowsControlOnly: Bool = false
    /// A toolbar default follows its position. Restoring it must remove the override.
    var restoreAnnotationDefault: (() -> Void)?
    var onChange: () -> Void = {}

    @State private var isRecording = false
    @State private var reservedAction: AnnotationHistoryShortcut?
    @State private var monitor: Any?
    @State private var controlRecording = ControlShortcutRecording()
    @MainActor private static var endActiveRecording: (() -> Void)?

    /// The label area keeps this width, bound or not; the capsule adds 9 pt of
    /// padding on each side, for the 136 pt column the 快捷键 page reserves.
    /// Both live inside the button, so the whole capsule is clickable — the
    /// pre-`×` shape.
    ///
    /// 92 → 118 in the 2026-10-24 pass: the four-modifier combinations
    /// (⌃⌥⇧⌘ + letter) were touching the capsule's trailing padding, and the
    /// owner asked for the slot to stop feeling cramped. The page's column is
    /// derived from this number, so the two cannot drift.
    private static let slotWidth: CGFloat = 118

    private var configuration: HotKeyConfiguration {
        HotKeyConfiguration(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers))
    }

    private var isBound: Bool { isAnnotationTool ? configuration.isAnnotationShortcut : configuration.isBound }
    private var isConflicting: Bool { conflictLabel != nil && !isRecording }

    private var labelText: String {
        if isRecording, let reservedAction { return "已用于\(reservedAction.rawValue)，请换键" }
        if isRecording { return "按下快捷键…" }
        return isBound ? configuration.displayString : "快捷键"
    }

    var body: some View {
        Group {
            if showsDefaultButton {
                // 8 pt keeps the 默认 button clear of the key slot; the button
                // itself uses the same neutral capsule as every other settings
                // control.
                HStack(spacing: 8) {
                    keySlot
                    pairedButton
                }
            } else {
                keySlot
            }
        }
        .opacity(isEnabled ? 1 : 0.6)
        // 恢复默认 lives in the page's own 默认 cell, outside this view, so
        // an external reset has to end an armed recording by itself — otherwise
        // the slot would keep saying 按下快捷键… with a fresh binding behind it.
        .onChange(of: keyCode) { stopRecording() }
        .onChange(of: modifiers) { stopRecording() }
        .onChange(of: layoutRevision) { reservedAction = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stopRecording()
        }
        .onDisappear { stopRecording() }
    }

    /// The button that sits beside the slot everywhere except the 快捷键 page.
    @ViewBuilder
    private var pairedButton: some View {
        if isRecording {
            NeutralCapsuleButton(
                title: "取消",
                height: NeutralControlMetrics.compactHeight,
                width: 46
            ) {
                stopRecording()
            }
        } else {
            NeutralCapsuleButton(
                title: "默认",
                height: NeutralControlMetrics.compactHeight,
                width: 46,
                help: (isAnnotationTool ? defaultConfiguration.isAnnotationShortcut : defaultConfiguration.isBound)
                    ? "恢复默认快捷键（\(defaultConfiguration.displayString)）"
                    : "清除快捷键（这一项没有默认键位）"
            ) {
                applyDefault()
            }
        }
    }

    /// `⌃⌥⌘A` while bound, `快捷键` while empty. Both variants occupy the same
    /// 118 pt + 18 pt padding capsule, and the button's label *is* that capsule.
    private var keySlot: some View {
        Button {
            isRecording ? stopRecording() : startRecording()
        } label: {
            HStack(spacing: 5) {
                if isConflicting {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .bold))
                }
                Text(labelText)
                    .font(.system(
                        size: 12,
                        weight: isBound || isRecording ? .semibold : .regular,
                        design: .rounded
                    ))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(foreground)
            .frame(minWidth: Self.slotWidth, minHeight: 22)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(border, lineWidth: isConflicting ? 1.2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(buttonHelp)
        .contextMenu {
            Button("重新录制") { startRecording() }
                .disabled(isRecording)
            Button("恢复默认") {
                applyDefault()
            }
            .disabled(restoreAnnotationDefault == nil && defaultConfiguration == configuration)
            Button("清除快捷键", role: .destructive) { clearBinding() }
                .disabled(!isBound)
        }
    }

    private var foreground: Color {
        if isRecording { return .white }
        if isConflicting { return scheme == .light ? Color(red: 0.67, green: 0.12, blue: 0.14) : .red }
        guard isBound else { return .secondary }
        // The sRGB accent at 12 pt over its own 12 % fill measures ~2.8:1 on
        // the dark ground (it is ~3.1:1 in light). Lifting the ink 25 % towards
        // white keeps the accent state while restoring the contrast; the fill
        // and hairline stay the user's accent.
        guard let lifted = NSColor.controlAccentColor
                  .blended(withFraction: scheme == .light ? 0.32 : 0.25, of: scheme == .light ? .black : .white)
        else { return .accentColor }
        return Color(nsColor: lifted)
    }

    private var background: Color {
        if isRecording { return .accentColor }
        if isConflicting { return Color.red.opacity(0.10) }
        return isBound ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)
    }

    private var border: Color {
        if isConflicting { return Color.red.opacity(0.55) }
        return isBound ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.12)
    }

    private var buttonHelp: String {
        if isRecording {
            return allowsControlOnly ? "按下组合键，或单独按下并松开 Control。Esc 取消，Delete 清除。"
                : "按下组合键。Esc 取消，Delete 清除。"
        }
        if let conflictLabel { return conflictLabel }
        return isBound ? "点击重新录制；右键可清除" : "点击录制快捷键"
    }

    private func startRecording() {
        Self.endActiveRecording?()
        isRecording = true
        Self.endActiveRecording = { stopRecording() }
        GlobalHotKeyCenter.shared.setShortcutRecorder { pressed in
            controlRecording.interrupt()
            report(handleShortcut(pressed, key: KeyCodeFormatter.keySymbol(pressed.keyCode), finish: stopRecording))
        }

        var events: NSEvent.EventTypeMask = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if allowsControlOnly { events.insert(.keyUp) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: events) { event in
            switch event.type {
            case .flagsChanged:
                if allowsControlOnly, controlRecording.releasedAlone(keyCode: event.keyCode, flags: event.modifierFlags) {
                    record(.controlOnly, finish: stopRecording)
                }
                return nil
            case .keyDown:
                if allowsControlOnly, !controlRecording.keyChanged(event) { return nil }
            case .keyUp:
                controlRecording.keyChanged(event)
                return event
            default:
                controlRecording.interrupt()
                return event
            }

            report(handleKeyDown(event, finish: stopRecording))
            return nil
        }
    }

    private func report(_ outcome: KeyOutcome) {
        switch outcome {
        case .finished: return
        case .invalid: reservedAction = nil
        case .reserved(let action): reservedAction = action
        }
        NSSound.beep()
    }

    enum KeyOutcome: Equatable {
        case finished
        case invalid
        case reserved(AnnotationHistoryShortcut)
    }

    /// Rejections leave recording armed. The monitor supplies its teardown so
    /// detached fixtures exercise the same bindings and rejection reasons.
    func handleKeyDown(_ event: NSEvent, finish: () -> Void) -> KeyOutcome {
        let pressed = HotKeyConfiguration(keyCode: UInt32(event.keyCode),
                                          modifiers: KeyCodeFormatter.carbonModifiers(from: event.modifierFlags))
        return handleShortcut(pressed, key: event.charactersIgnoringModifiers, finish: finish)
    }

    func handleShortcut(_ pressed: HotKeyConfiguration, key: String?, finish: () -> Void) -> KeyOutcome {
        switch Int(pressed.keyCode) {
        case kVK_Escape:
            finish()
        case kVK_Delete, kVK_ForwardDelete:
            record(.unbound, finish: finish)
        default:
            if isAnnotationTool {
                guard pressed.isAnnotationShortcut else { return .invalid }
                if let action = AnnotationHistoryShortcut(modifiers: pressed.modifiers, key: key) { return .reserved(action) }
            } else if !KeyCodeFormatter.isUsableGlobalHotKey(pressed.modifiers) {
                return .invalid
            }
            record(pressed, finish: finish)
        }
        return .finished
    }

    private func record(_ configuration: HotKeyConfiguration, finish: () -> Void) {
        keyCode = Int(configuration.keyCode)
        modifiers = Int(configuration.modifiers)
        finish()
        onChange()
    }

    private func stopRecording() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        reservedAction = nil
        controlRecording.reset()
        Self.endActiveRecording = nil
        GlobalHotKeyCenter.shared.setShortcutRecorder(nil)
    }

    func applyDefault() {
        if let restoreAnnotationDefault {
            restoreAnnotationDefault()
            stopRecording()
            onChange()
        } else {
            record(defaultConfiguration, finish: stopRecording)
        }
    }

    private func clearBinding() {
        record(.unbound, finish: stopRecording)
    }
}
