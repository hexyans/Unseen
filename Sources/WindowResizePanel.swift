import AppKit
import SwiftUI

@MainActor
final class WindowResizePanel: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private let service: WindowResizeService
    private let state = ResizeFormState()
    private let field = ResizeSizeField(string: "")
    private lazy var panel = makePanel()
    private var target: WindowResizeTarget?
    private var targetPID: pid_t?
    private var pending: Task<Void, Never>?

    init(service: WindowResizeService = WindowResizeService()) {
        self.service = service
        super.init()
    }

    static func parseSize(_ text: String) -> CGSize? {
        let normalized = text.folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let parts = normalized.components(separatedBy: CharacterSet(charactersIn: "×xX*"))
        guard parts.count == 2,
              let width = WindowResizeService.parseDimension(parts[0]),
              let height = WindowResizeService.parseDimension(parts[1]) else { return nil }
        return CGSize(width: width, height: height)
    }

    /// Resolve the window before presenting even a nonactivating panel. Keep this
    /// specific target throughout edits, including a retry after a constrained size.
    @discardableResult
    func prepare(for pid: pid_t?) -> NSPanel {
        pending?.cancel()
        pending = nil
        targetPID = pid
        target = nil
        state.targetTitle = nil
        state.busy = false
        state.needsPermission = false
        state.message = ""
        setField("")
        if let pid {
            do {
                let resolved = try service.resolve(pid: pid)
                target = resolved
                state.targetTitle = resolved.title
                setField(Self.sizeText(resolved.currentSize, rounded: true))
            } catch {
                present(error)
            }
        } else {
            state.message = "请先点选要调整的窗口，再打开窗口尺寸工具。"
        }
        return panel
    }

    func show(for pid: pid_t?) {
        if !(target != nil && pid == targetPID && panel.isKeyWindow) {
            prepare(for: pid)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) {
                let visible = screen.visibleFrame
                panel.setFrameOrigin(PanelPlacement.clamp(
                    CGPoint(x: visible.midX - panel.frame.width / 2,
                            y: visible.midY - panel.frame.height / 2),
                    size: panel.frame.size, visibleFrame: visible
                ))
            } else {
                panel.center()
            }
        }
        panel.setPresented(true)
        panel.contentView?.layoutSubtreeIfNeeded()
        if target != nil && pending == nil {
            field.focusWhenReady()
        }
    }

    private func submit() {
        guard let target, pending == nil else { return }
        guard let requested = Self.parseSize(field.currentEditor()?.string ?? field.stringValue) else {
            state.message = "请输入正整数宽高，例如 400 × 300。"
            field.selectText(nil)
            return
        }
        state.busy = true
        state.message = ""
        pending = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                let actual = try await service.resize(target, to: requested)
                guard !Task.isCancelled else { return }
                pending = nil
                state.busy = false
                if abs(actual.width - requested.width) < 0.01 && abs(actual.height - requested.height) < 0.01 {
                    dismiss()
                } else {
                    setField(Self.sizeText(actual, rounded: true))
                    state.message = "受应用尺寸限制，实际为 \(Self.sizeText(actual)) 点。"
                    field.isEnabled = true
                    field.focusWhenReady()
                }
            } catch {
                guard !Task.isCancelled else { return }
                pending = nil
                state.busy = false
                present(error)
            }
        }
    }

    private func present(_ error: Error) {
        state.message = error.localizedDescription
        state.needsPermission = (error as? WindowResizeError) == .permissionRequired
        if state.needsPermission {
            target = nil
            state.targetTitle = nil
        }
    }

    private func setField(_ text: String) {
        field.stringValue = text
        field.currentEditor()?.string = text
    }

    private static func sizeText(_ size: CGSize, rounded: Bool = false) -> String {
        func dimension(_ value: CGFloat) -> String {
            // Prefilled dimensions must round-trip through the editable ASCII syntax
            // even when the user's locale displays numbers with a different script.
            let style = FloatingPointFormatStyle<Double>.number.grouping(.never)
                .locale(Locale(identifier: "en_US_POSIX"))
            return Double(value).formatted(style.precision(.fractionLength(0...(rounded ? 0 : 2))))
        }
        return "\(dimension(size.width)) × \(dimension(size.height))"
    }

    private func dismiss() {
        pending?.cancel()
        pending = nil
        target = nil
        targetPID = nil
        panel.setPresented(false)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if target != nil && pending == nil { field.focusWhenReady() }
    }

    func windowDidResignKey(_ notification: Notification) {
        if panel.isVisible && pending == nil && targetPID != nil { dismiss() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)):
            submit()
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss()
        default:
            return false
        }
        return true
    }

    private func makePanel() -> ResizeInputPanel {
        field.identifier = NSUserInterfaceItemIdentifier("window-resize-size")
        field.setAccessibilityLabel("宽 × 高（点）")
        field.placeholderString = "400 × 300"
        field.font = .monospacedDigitSystemFont(ofSize: 22, weight: .medium)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.delegate = self

        let root = ResizeForm(state: state, field: field, onApply: { [weak self] in
            self?.submit()
        }, onCancel: { [weak self] in
            self?.dismiss()
        }, onPermission: { [weak self] in
            self?.dismiss()
            _ = KeyEventMonitor.requestAccessibilityPermission()
            KeyEventMonitor.openAccessibilitySettings()
        })
        let panel = ResizeInputPanel(contentRect: NSRect(x: 0, y: 0, width: 352, height: 218))
        panel.title = "调整窗口大小"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: root)
        return panel
    }
}

private final class ResizeSizeField: NSTextField {
    private var awaitingFocus = false

    // On a permission/error → editable transition SwiftUI can mount the field
    // after presentation. Deliver initial focus as soon as it joins the panel.
    func focusWhenReady() {
        awaitingFocus = window?.isKeyWindow != true
        if !awaitingFocus { selectText(nil) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if awaitingFocus && window?.isKeyWindow == true { focusWhenReady() }
    }
}

private final class ResizeInputPanel: ClipboardPanel {
    // The target application keeps its own menu bar while this panel borrows
    // keyboard focus. Route standard editing commands straight to our editor.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor = firstResponder as? NSTextView, editor.isFieldEditor,
              event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
        else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": editor.selectAll(nil)
        case "c": editor.copy(nil)
        case "x": editor.cut(nil)
        case "v": editor.pasteAsPlainText(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

@MainActor
private final class ResizeFormState: ObservableObject {
    @Published var targetTitle: String?
    @Published var message = ""
    @Published var needsPermission = false
    @Published var busy = false
}

private struct ResizeField: NSViewRepresentable {
    let field: NSTextField
    let enabled: Bool

    func makeNSView(context: Context) -> NSTextField { field }
    func updateNSView(_ view: NSTextField, context: Context) { view.isEnabled = enabled }
}

private struct ResizeForm: View {
    @ObservedObject var state: ResizeFormState
    let field: NSTextField
    let onApply: () -> Void
    let onCancel: () -> Void
    let onPermission: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("调整窗口大小", systemImage: "macwindow")
                .font(.system(size: 15, weight: .semibold))
            if let title = state.targetTitle {
                Text(verbatim: title)
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(title)
                VStack(alignment: .leading, spacing: 5) {
                    Text("宽 × 高（点）").font(.caption).foregroundStyle(.secondary)
                    ResizeField(field: field, enabled: !state.busy)
                        .frame(height: 27)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            }
            if !state.message.isEmpty {
                Text(verbatim: state.message)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer()
                NeutralCapsuleButton(title: state.targetTitle == nil ? "关闭" : "取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                if state.needsPermission {
                    NeutralCapsuleButton(title: "打开辅助功能设置", emphasis: .primary, action: onPermission)
                        .keyboardShortcut(.defaultAction)
                } else if state.targetTitle != nil {
                    NeutralCapsuleButton(title: "应用", emphasis: .primary, isEnabled: !state.busy, action: onApply)
                        .disabled(state.busy)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassSurface(cornerRadius: 14)
    }
}
