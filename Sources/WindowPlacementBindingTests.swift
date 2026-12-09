import AppKit
import Carbon.HIToolbox

@MainActor
enum WindowPlacementBindingTests {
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

        let suite = "UnseenPlacementBindings-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            check("placement: isolated preferences are available", false)
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        check("placement shortcut: ships as Control-Option-Space",
              settings.windowPlacementHotKeyConfiguration.displayString == "⌃⌥空格")
        settings.windowResizeHotKeyKeyCode = kVK_ANSI_O
        settings.windowResizeHotKeyModifiers = cmdKey
        settings.windowPlacementHotKeyKeyCode = kVK_ANSI_4
        settings.windowPlacementHotKeyModifiers = optionKey
        let saved = AppSettings(defaults: defaults)
        check("window tools: bindings persist independently",
              saved.windowResizeHotKeyConfiguration.displayString == "⌘O" &&
                  saved.windowPlacementHotKeyConfiguration.displayString == "⌥4")
        saved.restoreDefaultHotKey(.windowPlacement)
        check("window tools: restoring placement preserves the resize binding",
              saved.windowResizeHotKeyConfiguration == settings.windowResizeHotKeyConfiguration &&
                  saved.windowPlacementHotKeyConfiguration == .windowPlacement)

        let oldOrder: [MenuBarEntry] = [.ocr, .windowResize, .keyDisplay, .settings, .quit]
        saved.menuBarItemOrder = oldOrder.map(\.rawValue)
        saved.menuBarHiddenItems = [MenuBarEntry.windowResize.rawValue, MenuBarEntry.ocr.rawValue]
        let upgraded = saved.menuBarOrderValue
        check("placement: upgraded custom menus keep existing order and hidden rows",
              Array(upgraded.prefix(4)) == [.ocr, .windowResize, .windowPlacement, .keyDisplay] &&
                  saved.isMenuBarEntryHidden(.windowResize) && saved.isMenuBarEntryHidden(.ocr))
        let item = AppMenuBuilder.statusMenu(settings: saved, target: NSApp)
            .items.first { $0.title == MenuBarEntry.windowPlacement.title }
        check("placement: the status command names its bound gesture",
              item?.action == #selector(AppDelegate.placeWindowFromMenu(_:)) &&
                  item?.keyEquivalent == " " && item?.keyEquivalentModifierMask == [.control, .option])
    }

    private static func rendersSymbol(_ symbol: String) -> Bool {
        guard let data = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.tiffRepresentation,
              let rep = NSBitmapImageRep(data: data) else { return false }
        return (0..<rep.pixelsHigh).contains { y in
            (0..<rep.pixelsWide).contains { x in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 }
        }
    }
}
