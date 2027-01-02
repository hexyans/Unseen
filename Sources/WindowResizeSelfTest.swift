#if UNSEEN_SELFTEST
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
        let second = Window("项目笔记")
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
        checkForm(controller, panel: panel, access: access, pid: pid, check)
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
            // A second Return would write to the fake target if Escape left it bound.
            _ = controller.control(input, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
            await Task.yield()
            check("window resize: Escape dismisses without modifying the window",
                  cancelled && first.writes == beforeCancel && !panel.isVisible)
        }
        await checkTwoStepEntry(check)
        await checkSubmission(check)
        checkLocalGeometry(check)
        checkEntryPoints(check)
    }

    private static func checkSubmission(_ check: (String, Bool) -> Void) async {
        for width: CGFloat in [400, 640, 400.5] {
            let access = Access()
            let window = Window("受限尺寸")
            access.focused = window
            window.allowedSize = CGSize(width: width, height: 300)
            let controller = WindowResizePanel(service: WindowResizeService(access: access))
            let panel = controller.prepare(for: 712346)
            panel.contentView?.layoutSubtreeIfNeeded()
            guard let input = panel.contentView.flatMap({ textField(in: $0) }) else {
                check("window resize: locate submission field", false)
                return
            }
            func submit() async {
                input.stringValue = "400*300"
                _ = controller.control(input, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
                let deadline = ContinuousClock.now + .seconds(2)
                while controller.isSubmitting && ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            window.writeError = .unavailable
            await submit()
            window.writeError = nil
            await submit()
            check("window resize: retry succeeds for width \(width)", !controller.isSubmitting && window.writes.count == 1)
            // A hidden panel is never visible. A dismissed controller must ignore another Return.
            await submit()
            check("window resize: retry after error dismisses for width \(width)",
                  window.writes == [CGSize(width: 400, height: 300)] && !panel.isVisible)
        }
    }

    private static func checkTwoStepEntry(_ check: (String, Bool) -> Void) async {
        let access = Access()
        let window = Window("尺寸输入测试")
        access.focused = window
        let controller = WindowResizePanel(service: WindowResizeService(access: access))

        func openEditor() -> NSTextView? {
            let panel = controller.prepare(for: 712346)
            guard let view = panel.contentView else { return nil }
            view.layoutSubtreeIfNeeded()
            guard let input = textField(in: view), input.delegate === controller,
                  panel.makeFirstResponder(input), !panel.isVisible else { return nil }
            return input.currentEditor() as? NSTextView
        }
        func typeWidth(_ width: String, in editor: NSTextView, keypad: Bool = false) {
            editor.selectAll(nil)
            editor.insertText(width, replacementRange: editor.selectedRange())
            let characters = keypad ? "\u{3}" : "\r"
            guard let panel = editor.window as? NSPanel, !panel.isVisible,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: keypad ? .numericPad : [],
                                               timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                               characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: UInt16(keypad ? kVK_ANSI_KeypadEnter : kVK_Return)) else {
                check("window resize: create the hidden panel's Return event", false)
                return
            }
            check("window resize: the size field receives \(keypad ? "keypad Enter" : "Return") before the default button",
                  panel.performKeyEquivalent(with: event))
        }
        func waitForWrite(_ count: Int) async {
            let timeout = ContinuousClock.now + .seconds(1)
            while window.writes.count < count && ContinuousClock.now < timeout {
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        guard let tabEditor = openEditor(), let field = tabEditor.window?.contentView.flatMap({ textField(in: $0) }) else {
            check("window resize: start Tab editing", false)
            return
        }
        tabEditor.selectAll(nil)
        let filled = controller.control(field, textView: tabEditor, doCommandBy: #selector(NSResponder.insertTab(_:)))
        check("window resize: Tab replaces the selected initial size with the example",
              filled && tabEditor.string == "400 × 300")
        for (input, expected) in [("", "400 × 300"), ("420", "420 × 300"), (" × 320", "400 × 320"),
                                  ("４２０＊ ", "420 × 300"), ("0x", nil), ("510x380", nil)] {
            tabEditor.string = input
            if let expected {
                tabEditor.doCommand(by: #selector(NSResponder.insertTab(_:)))
                check("window resize: Tab fills only missing dimensions [\(input)]", tabEditor.string == expected)
                continue
            }
            let handled = controller.control(field, textView: tabEditor, doCommandBy: #selector(NSResponder.insertTab(_:)))
            check("window resize: normal Tab handling [\(input)]", !handled && tabEditor.string == input)
        }
        await Task.yield()
        check("window resize: Tab never submits", window.writes.isEmpty)
        guard let editor = openEditor() else {
            check("window resize: the hidden size field starts its real AppKit editing session", false)
            return
        }
        typeWidth("400", in: editor)
        await Task.yield()
        check("window resize: first Return selects the current height after the typed width without applying",
              editor.string == "400 × 600" && editor.selectedRange() == NSRange(location: 6, length: 3) && window.writes.isEmpty)
        editor.insertText("300", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await waitForWrite(1)
        check("window resize: second Return applies the replacement height",
              window.writes == [CGSize(width: 400, height: 300)])

        guard let keep = openEditor() else {
            check("window resize: the field can be edited again after applying", false)
            return
        }
        typeWidth("720", in: keep, keypad: true)
        check("window resize: reopening offers the newly bound window's current height",
              keep.string == "720 × 300" && keep.selectedRange() == NSRange(location: 6, length: 3) && window.writes.count == 1)
        keep.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await waitForWrite(2)
        check("window resize: pressing Return again accepts the offered height",
              window.writes == [CGSize(width: 400, height: 300), CGSize(width: 720, height: 300)])

        guard let cancel = openEditor() else {
            check("window resize: the size field can start another edit", false)
            return
        }
        typeWidth("0", in: cancel)
        check("window resize: an invalid single width stays in the field for correction",
              cancel.string == "0" && window.writes.count == 2)
        typeWidth("500", in: cancel)
        cancel.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        cancel.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await Task.yield()
        check("window resize: Escape between width and height cancels the pending edit", window.writes.count == 2)
    }

    private static func checkForm(_ controller: WindowResizePanel, panel: NSPanel, access: Access,
                                  pid: pid_t, _ check: (String, Bool) -> Void) {
        guard let view = panel.contentView, let input = textField(in: view) else {
            check("window resize: the size editor is available for offscreen layout checks", false)
            return
        }
        func editableFields(in root: NSView) -> [NSTextField] {
            if let field = root as? NSTextField, field.isEditable { return [field] }
            return root.subviews.flatMap { editableFields(in: $0) }
        }
        func fittedHeight(_ state: String, fieldCount: Int) -> CGFloat {
            view.layoutSubtreeIfNeeded()
            let height = view.bounds.height
            let fields = editableFields(in: view)
            let fieldsFit = fields.allSatisfy { view.bounds.contains($0.convert($0.bounds, to: view)) }
            print("[resize-layout] \(state) form=\(view.bounds.size) panel=\(panel.frame.size) top=\(panel.frame.maxY) fields=\(fields.count)")
            check("window resize: \(state) has the expected editable controls inside the panel",
                  height > 50 && abs(panel.frame.height - height) <= 1 &&
                  fields.count == fieldCount && fieldsFit && !panel.isVisible)
            return height
        }
        func edit(_ text: String) {
            input.stringValue = text
            input.currentEditor()?.string = text
            controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: input))
        }

        let regular = fittedHeight("normal form", fieldCount: 1)
        let originalTop = panel.frame.maxY
        let originalText = input.stringValue
        let originalWrites = access.focused?.writes
        edit("0 × 300")
        let handled = controller.control(input, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        let invalid = fittedHeight("invalid size", fieldCount: 1)
        check("window resize: invalid Return expands the form without applying or moving its top",
              handled && invalid > regular && panel.frame.maxY == originalTop && access.focused?.writes == originalWrites)
        edit(originalText)
        check("window resize: correcting the input removes the message and restores the compact height",
              fittedHeight("corrected size", fieldCount: 1) == regular && panel.frame.maxY == originalTop)

        let light = renderForm(panel, appearance: .aqua)
        let dark = renderForm(panel, appearance: .darkAqua)
        if let path = ProcessInfo.processInfo.environment["UNSEEN_TEST_OUT"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            for (name, bitmap) in [("light", light), ("dark", dark)] {
                do {
                    guard let data = bitmap?.representation(using: .png, properties: [:]) else {
                        check("window resize: render the \(name) form", false)
                        continue
                    }
                    try data.write(to: directory.appendingPathComponent("window-resize-\(name).png"), options: .atomic)
                } catch { check("window resize: write the \(name) form (\(error))", false) }
            }
        }
        check("window resize: the normal form renders distinctly in light and dark appearance",
              light != nil && dark != nil && light?.representation(using: .png, properties: [:]) != dark?.representation(using: .png, properties: [:]))

        func previewPixels() -> Data? {
            guard let image = renderForm(panel, appearance: .darkAqua)?.cgImage else { return nil }
            // The right quarter contains the miniature. The editor is to its left.
            let inset = image.width * 3 / 4
            let crop = CGRect(x: inset, y: 0, width: image.width - inset, height: image.height)
            guard let miniature = image.cropping(to: crop) else { return nil }
            return NSBitmapImageRep(cgImage: miniature).representation(using: .png, properties: [:])
        }
        edit("800 × 200")
        let wide = previewPixels()
        edit("200 × 800")
        let tall = previewPixels()
        check("window resize: editing dimensions redraws the aspect preview without a window write",
              wide != nil && tall != nil && wide != tall && access.focused?.writes == originalWrites)

        access.isTrusted = false
        _ = controller.prepare(for: pid)
        let permission = fittedHeight("permission request", fieldCount: 0)
        access.isTrusted = true
        _ = controller.prepare(for: nil)
        let missing = fittedHeight("missing target", fieldCount: 0)
        check("window resize: permission and target messages size themselves without reserving the input card",
              missing < regular && permission < invalid && panel.frame.maxY == originalTop)
        _ = controller.prepare(for: pid)
        check("window resize: resolving a target restores the form and its original dimensions",
              fittedHeight("resolved target", fieldCount: 1) == regular && input.stringValue == originalText)
    }

    /// Capture the real hosting view at Retina resolution without presenting its panel.
    private static func renderForm(_ panel: NSPanel, appearance name: NSAppearance.Name) -> NSBitmapImageRep? {
        guard let view = panel.contentView, let appearance = NSAppearance(named: name) else { return nil }
        let previous = panel.appearance
        defer { panel.appearance = previous }
        panel.appearance = appearance
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(size.width * 2)),
                                            pixelsHigh: Int(ceil(size.height * 2)), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = size
        appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: bitmap) }
        return bitmap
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
        let factoryItem = AppMenuBuilder.statusMenu(settings: settings, target: NSApp).items.first {
            $0.action == #selector(AppDelegate.resizeWindowFromMenu(_:))
        }
        check("window resize: the default menu and shortcut both use Command-O",
              !settings.isMenuBarEntryHidden(entry) && entry.hotKeyID == .windowResize &&
                  settings.hotKeyState(.windowResize).configuration.displayString == "⌘O" &&
                  factoryItem?.keyEquivalent == "o" && factoryItem?.keyEquivalentModifierMask == [.command])
        settings[keyPath: fields.keyCode] = kVK_ANSI_1
        settings[keyPath: fields.modifiers] = controlKey | optionKey
        let reopened = AppSettings(defaults: defaults)
        let menu = AppMenuBuilder.statusMenu(settings: reopened, target: NSApp)
        let item = menu.items.first { $0.title == reopened.menuBarTitle(for: entry) }
        check("window resize: a user binding survives reload and appears on the menu command",
              item?.action == #selector(AppDelegate.resizeWindowFromMenu(_:)) && item?.keyEquivalent == "1" &&
                  item?.keyEquivalentModifierMask == [.control, .option])
        reopened[keyPath: fields.keyCode] = Int(HotKeyConfiguration.unbound.keyCode)
        reopened[keyPath: fields.modifiers] = Int(HotKeyConfiguration.unbound.modifiers)
        let cleared = AppSettings(defaults: defaults)
        let clearedItem = AppMenuBuilder.statusMenu(settings: cleared, target: NSApp).items.first {
            $0.action == #selector(AppDelegate.resizeWindowFromMenu(_:))
        }
        check("window resize: an explicitly cleared shortcut survives reopening and clears the menu",
              cleared.hotKeyState(.windowResize).configuration == .unbound && clearedItem?.keyEquivalent == "")
        cleared.restoreDefaultHotKey(.windowResize)
        check("window resize: restoring the factory shortcut persists Command-O",
              cleared.hotKeyState(.windowResize).configuration.displayString == "⌘O" &&
              AppSettings(defaults: defaults).windowResizeHotKeyConfiguration == cleared.windowResizeHotKeyConfiguration)
    }
}
#endif
