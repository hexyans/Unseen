import AppKit
import Carbon.HIToolbox

@MainActor
enum WindowResizeSelfTest {
    /// Models two independent windows without consulting the window server or Accessibility.
    private final class Window: WindowResizeWindow {
        let title: String
        var frameSize = CGSize(width: 900, height: 600)
        var allowedSize: CGSize?
        var checkError: WindowResizeError?
        var writeError: WindowResizeError?
        var writes: [CGSize] = []

        init(_ title: String) { self.title = title }

        func ensureResizable() throws {
            if let checkError { throw checkError }
        }

        func size() throws -> CGSize { frameSize }

        func setSize(_ size: CGSize) throws {
            if let writeError { throw writeError }
            writes.append(size)
            frameSize = allowedSize ?? size
        }
    }

    private final class Access: WindowResizeAccess {
        var isTrusted = true
        var focused: Window?
        var lookups: [pid_t] = []

        func focusedWindow(pid: pid_t) throws -> any WindowResizeWindow {
            lookups.append(pid)
            guard let focused else { throw WindowResizeError.noWindow }
            return focused
        }
    }

    private final class PrivatePasteEditor: NSTextView {
        let pasteboard = NSPasteboard.withUniqueName()

        override func pasteAsPlainText(_ sender: Any?) {
            _ = readSelection(from: pasteboard, type: .string)
        }
    }

    static func run(_ check: (String, Bool) -> Void) async {
        let requested = CGSize(width: 400, height: 300)
        for input in ["400*300", "400 × 300", " 400x300 ", "400X300", "400＊300", "４００　ｘ　３００"] {
            check("window resize: parses \(input) in points", WindowResizePanel.parseSize(input) == requested)
        }
        for input in ["", "400", "0*300", "400*-300", "1.5x3", "400x300x20", "12ptx10",
                      "400x", "   ×300", "9999999999999999999999999999x3"] {
            check("window resize: rejects incomplete or invalid size [\(input)]", WindowResizePanel.parseSize(input) == nil)
        }

        let pid: pid_t = 712345
        let access = Access()
        let first = Window("First")
        let second = Window("Second")
        let service = WindowResizeService(access: access)
        access.focused = first
        do {
            let target = try service.resolve(pid: pid)
            check("window resize: captures the current window dimensions", target.currentSize == first.frameSize)
            access.focused = second
            let actual = try await service.resize(target, to: requested)
            check("window resize: reads back the requested size in points", actual == requested)
            check("window resize: switching focus after opening never redirects the operation",
                  access.lookups == [pid] && first.writes == [requested] && second.writes.isEmpty)

            let constrained = CGSize(width: 640, height: 480)
            first.allowedSize = constrained
            let readBack = try await service.resize(target, to: CGSize(width: 200, height: 100))
            check("window resize: reports the actual size enforced by the application", readBack == constrained)

            let beforeInvalid = first.writes
            for invalid in [CGSize.zero, CGSize(width: -1, height: 100), CGSize(width: CGFloat.infinity, height: 50)] {
                let error = await caught { _ = try await service.resize(target, to: invalid) }
                check("window resize: invalid dimensions never reach the target", error == .invalidSize && first.writes == beforeInvalid)
            }

            first.checkError = .unavailable
            let stale = await caught { _ = try await service.resize(target, to: requested) }
            check("window resize: a closed target never falls back to another window",
                  stale == .unavailable && access.lookups == [pid] && second.writes.isEmpty)
            first.checkError = nil
            first.writeError = .rejected
            let rejected = await caught { _ = try await service.resize(target, to: requested) }
            check("window resize: an application rejection reaches the panel", rejected == .rejected)
            first.writeError = nil
            access.isTrusted = false
            let revoked = await caught { _ = try await service.resize(target, to: requested) }
            check("window resize: revoking access while the editor is open prevents writes",
                  revoked == .permissionRequired && first.writes == beforeInvalid)
            access.isTrusted = true
        } catch {
            check("window resize: simulated read, resize and readback complete (\(error))", false)
        }

        access.focused = first
        for blocked in [WindowResizeError.fullScreen, .minimized, .notResizable, .unresponsive] {
            first.checkError = blocked
            let error = await caught { _ = try service.resolve(pid: pid) }
            check("window resize: reports target restriction \(blocked)", error == blocked)
        }
        first.checkError = nil
        access.focused = nil
        let missing = await caught { _ = try service.resolve(pid: pid) }
        check("window resize: an application without a window is handled", missing == .noWindow)

        access.isTrusted = false
        let beforeDenied = access.lookups
        let denied = await caught { _ = try service.resolve(pid: pid) }
        check("window resize: missing permission is reported before querying other apps",
              denied == .permissionRequired && access.lookups == beforeDenied)

        access.focused = second
        let localPID = ProcessInfo.processInfo.processIdentifier
        let localTarget = try? service.resolve(pid: localPID)
        check("window resize: resizing Unseen's own window requires no Accessibility prompt",
              localTarget?.currentSize == second.frameSize && access.lookups.last == localPID)
        access.isTrusted = true
        let controller = WindowResizePanel(service: service)
        let panel = controller.prepare(for: pid)
        panel.contentView?.layoutSubtreeIfNeeded()
        let input = panel.contentView.flatMap { textField(in: $0) }
        check("window resize: the editor opens prefilled with the bound window's size",
              input.flatMap { WindowResizePanel.parseSize($0.stringValue) } == second.frameSize)
        check("window resize: opening the editor leaves the target untouched", second.writes.isEmpty && !panel.isVisible)
        checkPaste(in: panel, check)
        if let input {
            input.stringValue = "400*300"
            let lookupsBeforeSubmit = access.lookups
            access.focused = first
            let handled = controller.control(input, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
            let deadline = ContinuousClock.now + .seconds(1)
            while second.writes.isEmpty && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(5))
            }
            check("window resize: Return applies the typed size to the editor's original window",
                  handled && second.writes == [requested] && access.lookups == lookupsBeforeSubmit)
            _ = controller.prepare(for: pid)
            let beforeCancel = first.writes
            let cancelled = controller.control(input, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))
            check("window resize: Escape dismisses without modifying the window", cancelled && first.writes == beforeCancel)
        }
        checkLocalGeometry(check)
        checkEntryPoints(check)
    }

    private static func checkPaste(in panel: NSPanel, _ check: (String, Bool) -> Void) {
        let editor = PrivatePasteEditor(frame: NSRect(x: 0, y: 0, width: 180, height: 24))
        defer {
            editor.pasteboard.releaseGlobally()
            editor.removeFromSuperview()
        }
        editor.isFieldEditor = true
        panel.contentView?.addSubview(editor)
        editor.string = "900 × 600"
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.pasteboard.setString("400*300", forType: .string)
        let tookFocus = panel.makeFirstResponder(editor)
        func command(_ character: String, keyCode: Int) -> Bool {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                               timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                               characters: character, charactersIgnoringModifiers: character,
                                               isARepeat: false, keyCode: UInt16(keyCode)) else { return false }
            return panel.performKeyEquivalent(with: event)
        }
        let selected = command("a", keyCode: kVK_ANSI_A)
        let pasted = command("v", keyCode: kVK_ANSI_V)
        check("window resize: Command-A and Command-V replace the dimension pair in the nonactivating panel",
              tookFocus && selected && pasted && editor.string == "400*300" && !panel.isVisible)
    }

    private static func checkLocalGeometry(_ check: (String, Bool) -> Void) {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 80, width: 600, height: 400),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.minSize = NSSize(width: 320, height: 240)
        window.maxSize = NSSize(width: 800, height: 600)
        let original = window.frame
        let local = LocalResizeWindow(window: window)
        for (requested, expected) in [
            (CGSize(width: 400, height: 300), CGSize(width: 400, height: 300)),
            (CGSize(width: 100, height: 180), CGSize(width: 320, height: 240)),
            (CGSize(width: 4096, height: 760), CGSize(width: 800, height: 600))
        ] {
            do {
                try local.setSize(requested)
                let frame = window.frame
                check("window resize: AppKit outer frame respects bounds and holds its top left at \(expected)",
                      frame.size == expected && frame.minX == original.minX && frame.maxY == original.maxY && !window.isVisible)
            } catch {
                check("window resize: direct offscreen AppKit resize completes (\(error))", false)
            }
        }
    }

    private static func caught(_ operation: () async throws -> Void) async -> WindowResizeError? {
        do { try await operation(); return nil }
        catch { return error as? WindowResizeError }
    }

    private static func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.identifier?.rawValue == "window-resize-size" {
            return field
        }
        for child in view.subviews {
            if let field = textField(in: child) { return field }
        }
        return nil
    }

    private static func checkEntryPoints(_ check: (String, Bool) -> Void) {
        check("window resize: available in auxiliary tools with a dedicated shortcut page",
              NavItem.groups.first { $0.0 == "辅助工具" }?.1.contains(.windowResize) == true &&
                  NavItem.windowResize.settingsSection == .windowResize &&
                  SettingsSection.windowResize.pageGroups.contains { $0.id == PageGroupID.windowResizeShortcut })

        let suite = "UnseenWindowResize-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite),
              let fields = AppSettings.globalShortcutFields(for: .windowResize) else {
            check("window resize: the global shortcut is configurable", false)
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let entry = MenuBarEntry.windowResize
        let oldOrder = MenuBarEntry.defaultOrder.filter { $0 != .windowResize && $0 != .keyDisplay }
        let customOrder = [.keyDisplay] + oldOrder
        let upgraded = AppSettings.normalizedMenuBarOrder(customOrder.map(\.rawValue))
        check("window resize: upgrading a custom menu places the new action beside the keyboard tool",
              upgraded == [.keyDisplay, .windowResize] + oldOrder)
        check("window resize: menu entry is visible by default and has no factory shortcut",
              !settings.isMenuBarEntryHidden(entry) && entry.hotKeyID == .windowResize &&
                  !settings.hotKeyState(.windowResize).configuration.isBound)
        settings[keyPath: fields.keyCode] = kVK_ANSI_1
        settings[keyPath: fields.modifiers] = controlKey | optionKey
        let reopened = AppSettings(defaults: defaults)
        let menu = AppMenuBuilder.statusMenu(settings: reopened, target: NSApp)
        let item = menu.items.first { $0.title == reopened.menuBarTitle(for: entry) }
        check("window resize: a user binding survives reload and appears on the menu command",
              item?.action == #selector(AppDelegate.resizeWindowFromMenu(_:)) && item?.keyEquivalent == "1" &&
                  item?.keyEquivalentModifierMask == [.control, .option])
        reopened.restoreDefaultHotKey(.windowResize)
        check("window resize: restoring the factory shortcut clears the binding",
              !reopened.hotKeyState(.windowResize).configuration.isBound)
    }
}
