#if UNSEEN_SELFTEST
import AppKit
import SwiftUI
import Carbon.HIToolbox

@MainActor
enum WindowPlacementBindingTests {
    @MainActor private final class MenuTarget: NSObject {
        var count = 0
        @objc func placeWindowFromMenu(_ sender: NSMenuItem) { count += 1 }
    }

    static func run(_ check: (String, Bool) -> Void) {
        for symbol in [NavItem.windowResize.symbol, HotKeyBindingID.windowResize.symbol, HotKeyBindingID.windowPlacement.symbol] {
            check("window tools: \(symbol) renders visible symbol pixels", rendersSymbol(symbol))
        }

        // Deliver the same transitions as Carbon without installing any machine-wide shortcut.
        var events: [String] = []
        let held = HeldHotKey(registrationID: 123, onPress: { events.append("down") },
                              onRelease: { events.append("up") }, onCancel: { events.append("cancel") })
        held.receive(pressed: false)
        held.receive(pressed: true)
        held.receive(pressed: true)
        held.receive(pressed: false)
        held.receive(pressed: false)
        check("placement shortcut: one press and release per physical hold", events == ["down", "up"])
        held.receive(pressed: true)
        held.cancel()
        held.receive(pressed: false)
        held.cancel()
        check("placement shortcut: rebinding a held key cancels exactly once",
              events == ["down", "up", "down", "cancel"])
        held.receive(pressed: true)
        held.receive(pressed: false)
        check("placement shortcut: a new gesture can succeed after cancellation",
              Array(events.suffix(2)) == ["down", "up"])

        let hold = WindowPlacementControlHold(held)
        for first in [kVK_Control, kVK_RightControl] {
            let second = first == kVK_Control ? kVK_RightControl : kVK_Control
            for last in [first, second] {
                for started in [false, true] {
                    events.removeAll()
                    hold.receive(.flagsChanged, flags: .maskControl, modifierCode: first)
                    if started { hold.beginPendingHold() }
                    hold.receive(.flagsChanged, flags: .maskControl, modifierCode: second)
                    hold.beginPendingHold()
                    hold.receive(.flagsChanged, flags: .maskControl, modifierCode: last == second ? first : second)
                    hold.beginPendingHold()
                    hold.receive(.flagsChanged, flags: [], modifierCode: last)
                    check("placement Control: two keys cancel before and during a preview \(first)-\(last) active=\(started)",
                          events == (started ? ["down", "cancel"] : []))
                    events.removeAll()
                    hold.receive(.flagsChanged, flags: .maskControl, modifierCode: last)
                    hold.beginPendingHold()
                    hold.receive(.flagsChanged, flags: [], modifierCode: last)
                    check("placement Control: a new hold works after both keys are up", events == ["down", "up"])
                }
            }
        }

        let bothControls = [kVK_Control, kVK_RightControl].allSatisfy { code in
            var recorder = ControlShortcutRecording()
            let flags: [NSEvent.ModifierFlags] = [[], .control, [], []]
            return flags.map { recorder.releasedAlone(keyCode: UInt16(code), flags: $0) } == [false, false, true, false]
        }
        check("placement recorder: either Control key records once on an uninterrupted release", bothControls)
        var recorder = ControlShortcutRecording()
        let chord: [(Int, NSEvent.ModifierFlags)] = [(kVK_Control, .control), (kVK_Option, [.control, .option]),
                                                     (kVK_Option, .control), (kVK_Control, [])]
        let chordResults = chord.map { code, flags in recorder.releasedAlone(keyCode: UInt16(code), flags: flags) }
        check("placement recorder: a Control-Option chord does not record as Control", !chordResults.contains(true))
        _ = recorder.releasedAlone(keyCode: UInt16(kVK_Control), flags: .control)
        recorder.interrupt()
        check("placement recorder: a key-down or click interrupts the Control candidate",
              !recorder.releasedAlone(keyCode: UInt16(kVK_Control), flags: []))

        // Both keys report the same .control flag until the last one is up.
        for first in [kVK_Control, kVK_RightControl] {
            let other = first == kVK_Control ? kVK_RightControl : kVK_Control
            for last in [first, other] {
                let released = last == first ? other : first
                var chord = ControlShortcutRecording()
                let events: [(Int, NSEvent.ModifierFlags)] = [
                    (first, .control), (other, .control), (released, .control), (last, []),
                    (last, .control), (last, [])
                ]
                let results = events.map { code, flags in
                    chord.releasedAlone(keyCode: UInt16(code), flags: flags)
                }
                check("placement recorder: two Controls do not bind, the next tap does, \(first) to \(last)",
                      results == [false, false, false, false, false, true])
            }
        }
        _ = recorder.releasedAlone(keyCode: UInt16(kVK_Control), flags: .control)
        check("placement recorder: a release from a different Control cannot complete a tap",
              !recorder.releasedAlone(keyCode: UInt16(kVK_RightControl), flags: []))

        checkHeldKeys(check)

        let suite = "UnseenPlacementBindings-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            check("placement: isolated preferences are available", false)
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        func menuItem(_ prefs: AppSettings) -> NSMenuItem? {
            AppMenuBuilder.statusMenu(settings: prefs, target: NSApp)
                .items.first { $0.action == #selector(AppDelegate.placeWindowFromMenu(_:)) }
        }
        let control = HotKeyConfiguration(keyCode: UInt32(kVK_Control), modifiers: UInt32(controlKey))
        check("placement shortcut: new installations use Control alone",
              settings.windowPlacementHotKeyConfiguration == control && control.displayString == "⌃ Control")
        settings.windowResizeHotKeyKeyCode = kVK_ANSI_L
        settings.windowResizeHotKeyModifiers = cmdKey
        settings.windowPlacementHotKeyKeyCode = kVK_ANSI_4
        settings.windowPlacementHotKeyModifiers = optionKey
        let saved = AppSettings(defaults: defaults)
        check("window tools: bindings persist independently",
              saved.windowResizeHotKeyConfiguration.displayString == "⌘L" &&
                  saved.windowPlacementHotKeyConfiguration.displayString == "⌥4")
        let custom = menuItem(saved)
        check("placement shortcut: the status command shows a custom key equivalent",
              custom?.keyEquivalent == "4" && custom?.keyEquivalentModifierMask == [.option])
        saved.windowPlacementHotKeyKeyCode = Int(HotKeyConfiguration.unbound.keyCode)
        saved.windowPlacementHotKeyModifiers = Int(HotKeyConfiguration.unbound.modifiers)
        let cleared = AppSettings(defaults: defaults)
        let clearItem = menuItem(cleared)
        check("placement shortcut: an explicitly cleared slot stays clear after reopening",
              cleared.windowPlacementHotKeyConfiguration == .unbound &&
                  clearItem?.keyEquivalent == "" && clearItem?.toolTip?.contains("⌃ Control") != true)
        saved.restoreDefaultHotKey(.windowPlacement)
        check("window tools: restoring placement preserves the resize binding",
              saved.windowResizeHotKeyConfiguration == settings.windowResizeHotKeyConfiguration &&
                  saved.windowPlacementHotKeyConfiguration == control && AppSettings(defaults: defaults).windowPlacementHotKeyConfiguration == control)

        let oldOrder: [MenuBarEntry] = [.ocr, .windowResize, .keyDisplay, .settings, .quit]
        saved.menuBarItemOrder = oldOrder.map(\.rawValue)
        saved.menuBarHiddenItems = [MenuBarEntry.windowResize.rawValue, MenuBarEntry.ocr.rawValue]
        let upgraded = saved.menuBarOrderValue
        check("placement: upgraded custom menus keep existing order and hidden rows",
              Array(upgraded.prefix(4)) == [.ocr, .windowResize, .windowPlacement, .keyDisplay] &&
                  saved.isMenuBarEntryHidden(.windowResize) && saved.isMenuBarEntryHidden(.ocr))
        // Dispatch only to a detached status menu with a local target.
        let target = MenuTarget()
        let menu = AppMenuBuilder.statusMenu(settings: saved, target: target)
        let item = menu.items.first { $0.action == #selector(AppDelegate.placeWindowFromMenu(_:)) }
        check("placement: the status command names its bound gesture",
              item?.keyEquivalent == "⌃" && item?.keyEquivalentModifierMask == [] && item?.badge == nil &&
                  item?.toolTip?.contains("⌃ Control") == true)

        func matches(_ menu: NSMenu, _ key: String, _ flags: NSEvent.ModifierFlags) -> Bool? {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                               windowNumber: 0, context: nil, characters: key,
                                               charactersIgnoringModifiers: key, isARepeat: false, keyCode: UInt16(kVK_ANSI_6))
            else { return nil }
            return menu.performKeyEquivalent(with: event)
        }
        check("placement: ordinary keys and Control chords pass through the gesture hint",
              matches(menu, "6", []) == false && matches(menu, "^", .shift) == false &&
                  matches(menu, "6", .control) == false && target.count == 0)
        check("placement: a literal Control glyph does not invoke the command",
              matches(menu, "⌃", []) == false && target.count == 0)
        if let item { menu.performActionForItem(at: menu.index(of: item)) }
        check("placement: selecting the menu command still places once", target.count == 1)
        saved.windowPlacementHotKeyKeyCode = kVK_ANSI_6
        saved.windowPlacementHotKeyModifiers = controlKey
        let rebound = AppMenuBuilder.statusMenu(settings: saved, target: target)
        check("placement: a configured Control chord still invokes the command",
              matches(rebound, "6", .control) == true && target.count == 2)
    }

    private static func checkHeldKeys(_ check: (String, Bool) -> Void) {
        let control = UInt16(kVK_Control)
        func key(_ code: Int, _ type: NSEvent.EventType, flags: NSEvent.ModifierFlags = [],
                 repeating: Bool = false) -> NSEvent {
            let text = code == kVK_ANSI_K ? "k" : "j"
            return NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                                    windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                                    isARepeat: repeating, keyCode: UInt16(code))!
        }
        var tap = ControlShortcutRecording()
        func pressed() { _ = tap.releasedAlone(keyCode: control, flags: .control) }
        func released() -> Bool { tap.releasedAlone(keyCode: control, flags: []) }
        let down = key(kVK_ANSI_K, .keyDown)
        let up = key(kVK_ANSI_K, .keyUp)
        let repeated = key(kVK_ANSI_K, .keyDown, flags: .control, repeating: true)
        var finishes = 0
        let slot = HotKeyRecorderView(keyCode: .constant(0), modifiers: .constant(0), allowsControlOnly: true)
        func press(_ event: NSEvent) {
            if tap.keyChanged(event) { _ = slot.handleKeyDown(event) { finishes += 1 } }
        }

        for keyFirst in [true, false] {
            press(down)
            pressed()
            if keyFirst { tap.keyChanged(up) }
            check("placement recorder: no Control tap with K held, K released first=\(keyFirst)", !released())
            if !keyFirst { tap.keyChanged(up) }
            pressed()
            check("placement recorder: fresh tap works after both releases", released())
        }
        press(down)
        pressed()
        press(repeated)
        check("placement recorder: a repeat with new modifiers cannot bind ⌃K", finishes == 0 && !released())
        tap.keyChanged(up)
        pressed()
        check("placement recorder: one release clears a repeated key", released())

        press(down)
        press(key(kVK_ANSI_J, .keyDown))
        tap.keyChanged(up)
        pressed()
        check("placement recorder: J remains down after K is up", !released())
        tap.reset()
        pressed()
        check("placement recorder: a new session forgets held keys", released())
        pressed()
        let beforeChord = finishes
        press(key(kVK_ANSI_K, .keyDown, flags: .control))
        check("placement recorder: an intentional ⌃K still commits once", finishes == beforeChord + 1 && !released())
    }

    private static func rendersSymbol(_ symbol: String) -> Bool {
        guard let data = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.tiffRepresentation,
              let rep = NSBitmapImageRep(data: data) else { return false }
        return (0..<rep.pixelsHigh).contains { y in
            (0..<rep.pixelsWide).contains { x in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 }
        }
    }
}
#endif
