import AppKit
import SwiftUI

@MainActor
final class WindowResizePanel: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private static let exampleSize = CGSize(width: 400, height: 300)
    private let service: WindowResizeService
    private let state = ResizeFormState()
    private let field = ResizeSizeField(string: "")
    private var formController: NSHostingController<ResizeForm>?
    private lazy var panel = makePanel()
    private var target: WindowResizeTarget?
    private var targetPID: pid_t?
    private var pending: Task<Void, Never>?
    var isSubmitting: Bool { pending != nil }

    init(service: WindowResizeService = WindowResizeService()) {
        self.service = service
        super.init()
    }

    static func parseSize(_ text: String) -> CGSize? {
        let parts = sizeParts(text)
        guard parts.count == 2,
              let width = WindowResizeService.parseDimension(parts[0]),
              let height = WindowResizeService.parseDimension(parts[1]) else { return nil }
        return CGSize(width: width, height: height)
    }

    private static func sizeParts(_ text: String) -> [String] {
        normalizedInput(text).components(separatedBy: CharacterSet(charactersIn: "×xX*"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private static func normalizedInput(_ text: String) -> String {
        text.folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Resolve the window before presenting even a nonactivating panel. Keep this
    /// specific target throughout edits, including a retry after an error.
    @discardableResult
    func prepare(for pid: pid_t?) -> NSPanel {
        pending?.cancel()
        pending = nil
        targetPID = pid
        target = nil
        state.targetTitle = nil
        state.currentSize = nil
        state.busy = false
        state.needsPermission = false
        state.message = ""
        setField("")
        if let pid {
            do {
                let resolved = try service.resolve(pid: pid)
                target = resolved
                state.targetTitle = resolved.title
                state.currentSize = resolved.currentSize
                setField(Self.sizeText(resolved.currentSize, rounded: true))
            } catch {
                present(error)
            }
        } else {
            state.message = "请先点选要调整的窗口，再打开窗口尺寸工具。"
        }
        fitPanel()
        return panel
    }

    func show(for pid: pid_t?) {
        if !(target != nil && pid == targetPID && panel.isKeyWindow) {
            prepare(for: pid)
            if let screen = DisplayCoordinates.screen(at: NSEvent.mouseLocation, in: NSScreen.screens, frame: \.frame) {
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
        if target != nil && !isSubmitting {
            field.focusWhenReady()
        }
    }

    private func submit() {
        guard let target, !isSubmitting else { return }
        guard let requested = Self.parseSize(field.currentEditor()?.string ?? field.stringValue) else {
            state.message = "长和宽都要填正整数，例如 400 × 300。"
            fitPanel()
            field.selectText(nil)
            return
        }
        state.busy = true
        state.message = ""
        pending = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                // A successful resize may be snapped to the application's allowed sizes.
                _ = try await service.resize(target, to: requested)
                guard !Task.isCancelled else { return }
                pending = nil
                state.busy = false
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                pending = nil
                state.busy = false
                present(error)
                fitPanel()
            }
        }
    }

    private func present(_ error: Error) {
        state.message = error.localizedDescription
        state.needsPermission = (error as? WindowResizeError) == .permissionRequired
        if state.needsPermission {
            target = nil
            state.targetTitle = nil
            state.currentSize = nil
        }
    }

    private func setField(_ text: String) {
        field.stringValue = text
        field.currentEditor()?.string = text
        state.proposed = Self.parseSize(text)
    }

    fileprivate static func sizeText(_ size: CGSize, rounded: Bool = false) -> String {
        func dimension(_ value: CGFloat) -> String {
            // Prefilled dimensions must round-trip through the editable ASCII syntax
            // even when the user's locale displays numbers with a different script.
            let style = FloatingPointFormatStyle<Double>.number.grouping(.never)
                .locale(Locale(identifier: "en_US_POSIX"))
            return Double(value).formatted(style.precision(.fractionLength(0...(rounded ? 0 : 2))))
        }
        return "\(dimension(size.width)) × \(dimension(size.height))"
    }

    func controlTextDidChange(_ notification: Notification) {
        updateEditedSize(field.currentEditor()?.string ?? field.stringValue)
    }

    private func updateEditedSize(_ text: String) {
        state.proposed = Self.parseSize(text)
        if !state.message.isEmpty {
            state.message = ""
            fitPanel()
        }
    }

    private func fitPanel() {
        let window = panel
        guard let formController else { return }
        formController.view.layoutSubtreeIfNeeded()
        let proposal = CGSize(width: ResizeForm.width, height: .greatestFiniteMagnitude)
        let height = ceil(formController.sizeThatFits(in: proposal).height)
        guard height.isFinite, height > 0, window.frame.height != height else { return }
        var frame = window.frame
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        if window.isVisible, let visible = window.screen?.visibleFrame {
            frame.origin = PanelPlacement.clamp(frame.origin, size: frame.size, visibleFrame: visible)
        }
        window.setFrame(frame, display: window.isVisible)
    }

    private func dismiss() {
        pending?.cancel()
        pending = nil
        target = nil
        targetPID = nil
        panel.setPresented(false)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if target != nil && !isSubmitting { field.focusWhenReady() }
    }

    func windowDidResignKey(_ notification: Notification) {
        if panel.isVisible && !isSubmitting && targetPID != nil { dismiss() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)):
            handleReturn(in: textView)
        case #selector(NSResponder.insertTab(_:)):
            guard let current = state.currentSize else { return false }
            let input = textView.string
            let selectedInitialSize = input == Self.sizeText(current, rounded: true)
                && textView.selectedRange() == NSRange(location: 0, length: input.utf16.count)
            return completeSize(selectedInitialSize ? "" : input, using: Self.exampleSize, in: textView)
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss()
        default:
            return false
        }
        return true
    }

    private func handleReturn(in editor: NSTextView) {
        guard target != nil, !isSubmitting else { return }
        let input = field.currentEditor()?.string ?? field.stringValue
        if WindowResizeService.parseDimension(Self.normalizedInput(input)) != nil,
           let current = state.currentSize, completeSize(input, using: current, in: editor) { return }
        submit()
    }

    private func completeSize(_ input: String, using size: CGSize, in editor: NSTextView) -> Bool {
        guard target != nil, !isSubmitting, !editor.hasMarkedText() else {
            return false
        }
        var parts = Self.sizeParts(input)
        if parts.count == 1 { parts.append("") }
        guard parts.count == 2, let missing = parts.firstIndex(of: "") else { return false }
        for index in parts.indices where parts[index].isEmpty {
            let value = index == 0 ? size.width : size.height
            guard let dimension = Int32(exactly: value.rounded(.toNearestOrEven)) else { return false }
            parts[index] = String(dimension)
        }
        let dimensions = parts.joined(separator: " × ")
        guard Self.parseSize(dimensions) != nil else { return false }
        setField(dimensions)
        editor.string = dimensions
        let start = missing == 0 ? 0 : parts[0].utf16.count + 3
        editor.setSelectedRange(NSRange(location: start, length: parts[missing].utf16.count))
        updateEditedSize(dimensions)
        return true
    }

    private func makePanel() -> ResizeInputPanel {
        field.identifier = NSUserInterfaceItemIdentifier("window-resize-size")
        field.setAccessibilityLabel("长 × 宽（点）")
        field.placeholderString = Self.sizeText(Self.exampleSize)
        field.font = .monospacedDigitSystemFont(ofSize: 22, weight: .medium)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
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
        let panel = ResizeInputPanel(contentRect: NSRect(x: 0, y: 0, width: ResizeForm.width, height: 170))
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
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        formController = host
        panel.contentView = host.view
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
    // Let the field handle Return before the default Apply button, and handle
    // editing shortcuts while the target application still owns the menu bar.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor = firstResponder as? NSTextView, editor.isFieldEditor else {
            return super.performKeyEquivalent(with: event)
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty, event.charactersIgnoringModifiers == "\r" || event.charactersIgnoringModifiers == "\u{3}" {
            if editor.hasMarkedText() { return false }
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            return true
        }
        guard modifiers == .command else { return super.performKeyEquivalent(with: event) }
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
    @Published var currentSize: CGSize?
    @Published var proposed: CGSize?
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

    static let width: CGFloat = 360

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Image(systemName: HotKeyBindingID.windowResize.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 33, height: 33)
                    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("调整窗口大小").font(.system(size: 15, weight: .semibold))
                    if let title = state.targetTitle {
                        Text(verbatim: title)
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle).help(title)
                    }
                }
            }
            if state.targetTitle != nil {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("长 × 宽（点）")
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                        ResizeField(field: field, enabled: !state.busy)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: 29)
                    }
                    ResizeAspectPreview(size: state.proposed)
                        .frame(width: 65, height: 42)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.09)) }
            }
            if !state.message.isEmpty {
                Text(verbatim: state.message)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if let current = state.currentSize {
                    Text("当前 " + WindowResizePanel.sizeText(current) + " 点")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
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
        .padding(16)
        .frame(width: Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .glassSurface(cornerRadius: 14)
    }
}

/// A live outline shows how the entered dimensions change the window's proportions.
private struct ResizeAspectPreview: View {
    let size: CGSize?

    var body: some View {
        Canvas { context, bounds in
            guard let size, size.width > 0, size.height > 0 else { return }
            let scale = min((bounds.width - 4) / size.width, (bounds.height - 4) / size.height)
            let width = max(1, size.width * scale), height = max(1, size.height * scale)
            let rect = CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2,
                              width: width, height: height)
            let radius = min(4, min(width, height) / 2)
            let outline = Path(roundedRect: rect, cornerRadius: radius)
            context.fill(outline, with: .color(.primary.opacity(0.06)))
            context.stroke(outline, with: .color(.secondary), lineWidth: 1)
            if height >= 12, width >= 10 {
                var bar = Path()
                bar.move(to: CGPoint(x: rect.minX + 1, y: rect.minY + 6))
                bar.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.minY + 6))
                context.stroke(bar, with: .color(.secondary.opacity(0.7)), lineWidth: 1)
            }
        }
    }
}
