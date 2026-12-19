import Foundation

extension AppSettings {
    var menuBarOrderValue: [MenuBarEntry] {
        Self.normalizedMenuBarOrder(menuBarItemOrder)
    }

    /// The label the status menu should use for `entry`.
    func menuBarTitle(for entry: MenuBarEntry) -> String {
        let custom = (menuBarCustomTitles[entry.rawValue] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? entry.title : custom
    }

    /// Store (or clear, when blank) one status-menu label. Whitespace-only
    /// input is treated as "use the default", which is what the inline editor
    /// promises.
    func setMenuBarTitle(_ title: String, for entry: MenuBarEntry) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var titles = menuBarCustomTitles
        if trimmed.isEmpty {
            titles.removeValue(forKey: entry.rawValue)
        } else {
            titles[entry.rawValue] = String(trimmed.prefix(48))
        }
        guard titles != menuBarCustomTitles else { return }
        menuBarCustomTitles = titles
    }

    /// Drop unknown rows and blank labels from a hand-edited plist.
    ///
    /// The legacy `capture` key is dropped here: one old label cannot name the
    /// four capture rows that replaced it, and applying it to all four would
    /// make the menu unreadable. The four rows fall back to their canonical
    /// titles; the order and hidden positions survive the same migration.
    static func normalizedMenuBarCustomTitles(_ raw: [String: String]) -> [String: String] {
        var titles: [String: String] = [:]
        for (key, value) in raw {
            guard MenuBarEntry(rawValue: key) != nil else { continue }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            titles[key] = String(trimmed.prefix(48))
        }
        return titles
    }

    var menuBarHiddenSet: Set<String> {
        Set(Self.normalizedMenuBarHidden(menuBarHiddenItems))
    }

    func isMenuBarEntryHidden(_ entry: MenuBarEntry) -> Bool {
        !entry.isPinned && menuBarHiddenSet.contains(entry.rawValue)
    }

    func setMenuBarEntry(_ entry: MenuBarEntry, hidden: Bool) {
        guard !entry.isPinned else { return }
        var hiddenItems = Self.normalizedMenuBarHidden(menuBarHiddenItems)
        if hidden {
            if !hiddenItems.contains(entry.rawValue) { hiddenItems.append(entry.rawValue) }
        } else {
            hiddenItems.removeAll { $0 == entry.rawValue }
        }
        menuBarHiddenItems = hiddenItems
    }

    /// Move one row by one position (the arrow buttons). Pinned rows and the
    /// pinned tail are immovable, so the user cannot hide 设置 / 退出 by
    /// parking another row after them.
    func moveMenuBarEntry(_ entry: MenuBarEntry, offset: Int) {
        guard !entry.isPinned else { return }
        var order = menuBarOrderValue
        guard let index = order.firstIndex(of: entry) else { return }
        let target = index + offset
        guard order.indices.contains(target), !order[target].isPinned else { return }
        order.swapAt(index, target)
        menuBarItemOrder = order.map(\.rawValue)
    }

    /// Drop `entry` immediately before `target` (the drag handle). Both ends
    /// must be movable; dropping onto the pinned tail is ignored.
    func moveMenuBarEntry(_ entry: MenuBarEntry, before target: MenuBarEntry) {
        guard !entry.isPinned, !target.isPinned, entry != target else { return }
        var order = menuBarOrderValue
        guard let from = order.firstIndex(of: entry),
              let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(entry, at: from < to ? to - 1 : to)
        menuBarItemOrder = order.map(\.rawValue)
    }

    /// Known rows in the stored order, followed by any row the stored order is
    /// missing (in declaration order), with 设置 / 退出 forced to the tail.
    ///
    /// Older builds stored one `capture` row for all four capture modes. A
    /// stored `"capture"` expands **in place** into the four rows, so an
    /// upgraded user keeps the same position and the same visibility; the
    /// array is only rewritten (cleanly) the next time the user reorders.
    static func normalizedMenuBarOrder(_ raw: [String]) -> [MenuBarEntry] {
        var order: [MenuBarEntry] = []
        for value in raw {
            if value == MenuBarEntry.legacyCaptureRawValue {
                for entry in MenuBarEntry.captureEntries where !order.contains(entry) {
                    order.append(entry)
                }
                continue
            }
            guard let entry = MenuBarEntry(rawValue: value), !order.contains(entry) else { continue }
            order.append(entry)
        }
        // Put the new tool alongside the other tools in an existing customized menu.
        if !order.contains(.windowResize), let neighbor = order.firstIndex(of: .keyDisplay) {
            order.insert(.windowResize, at: neighbor + 1)
        }
        if !order.contains(.windowPlacement), let neighbor = order.firstIndex(of: .windowResize) {
            order.insert(.windowPlacement, at: neighbor + 1)
        }
        if !order.contains(.privacyScreen), let neighbor = order.firstIndex(of: .camera) {
            order.insert(.privacyScreen, at: neighbor + 1)
        }
        for entry in MenuBarEntry.allCases where !order.contains(entry) {
            order.append(entry)
        }
        let pinned = Set(MenuBarEntry.pinned)
        order.removeAll { pinned.contains($0) }
        order.append(contentsOf: MenuBarEntry.pinned)
        return order
    }

    /// Pinned rows and unknown values are dropped, duplicates collapse, and a
    /// legacy `"capture"` hides all four capture rows (the old toggle hid the
    /// single row that carried the whole submenu).
    static func normalizedMenuBarHidden(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var hidden: [String] = []
        func append(_ value: String) {
            guard let entry = MenuBarEntry(rawValue: value), !entry.isPinned else { return }
            guard seen.insert(value).inserted else { return }
            hidden.append(value)
        }
        for value in raw {
            if value == MenuBarEntry.legacyCaptureRawValue {
                MenuBarEntry.captureEntries.forEach { append($0.rawValue) }
            } else {
                append(value)
            }
        }
        return hidden
    }
}
