import AppKit
import SwiftUI

extension SettingsView {
    // MARK: - 统一的快捷键位

    /// One editable shortcut row: the live bindings plus the default the
    /// recorder's 默认 button restores.
    private struct HotKeySlot: Identifiable {
        let id: HotKeyBindingID
        let keyCode: Binding<Int>
        let modifiers: Binding<Int>
        let defaultConfiguration: HotKeyConfiguration
        let isEnabled: Bool
        var restoreAnnotationDefault: (() -> Void)?
    }

    /// The conflict scan needs values only. Building live SwiftUI bindings
    /// for every row would repeat the same work for every visible recorder.
    private var shortcutBindings: [HotKeyBinding] {
        HotKeyGroup.allCases.flatMap(\.members).map { id in
            let state = settings.hotKeyState(id)
            return HotKeyBinding(id: id.rawValue, title: id.title,
                                 configuration: state.configuration, isEnabled: state.enabled)
        }
    }

    /// One row's live bindings plus its shipped default.
    private func hotKeySlot(_ id: HotKeyBindingID) -> HotKeySlot {
        if let tool = id.annotationTool {
            return HotKeySlot(
                id: id,
                keyCode: Binding(
                    get: { Int(settings.annotationToolConfiguration(tool).keyCode) },
                    set: { newValue in
                        var updated = settings.annotationToolConfiguration(tool)
                        updated.keyCode = UInt32(max(0, newValue))
                        settings.setAnnotationToolConfiguration(updated, for: tool)
                    }
                ),
                modifiers: Binding(
                    get: { Int(settings.annotationToolConfiguration(tool).modifiers) },
                    set: { newValue in
                        var updated = settings.annotationToolConfiguration(tool)
                        updated.modifiers = UInt32(max(0, newValue))
                        settings.setAnnotationToolConfiguration(updated, for: tool)
                    }
                ),
                defaultConfiguration: settings.defaultAnnotationToolConfiguration(tool),
                // Overlay-local: there is no feature switch to gate it, and the
                // overlay simply matches it while it is open.
                isEnabled: true,
                restoreAnnotationDefault: { settings.restoreDefaultHotKey(id) }
            )
        }

        guard let fields = AppSettings.globalShortcutFields(for: id) else {
            preconditionFailure("Expected global shortcut fields for \(id)")
        }
        return HotKeySlot(
            id: id,
            keyCode: binding(fields.keyCode),
            modifiers: binding(fields.modifiers),
            defaultConfiguration: fields.factory,
            isEnabled: settings.hotKeyState(id).enabled
        )
    }

    func shortcutRecorder(_ id: HotKeyBindingID) -> HotKeyRecorderView {
        let slot = hotKeySlot(id)
        return HotKeyRecorderView(
            keyCode: slot.keyCode, modifiers: slot.modifiers,
            defaultConfiguration: slot.defaultConfiguration,
            conflictLabel: conflictLabel(for: id),
            layoutRevision: shortcutLayoutRevision,
            isAnnotationTool: id.annotationTool != nil,
            restoreAnnotationDefault: slot.restoreAnnotationDefault,
            onChange: { model.hotKeySettingsDidChange() }
        )
    }

    private func conflictLabel(for id: HotKeyBindingID, among bindings: [HotKeyBinding]? = nil) -> String? {
        HotKeyConflicts.warning(for: id, among: bindings ?? shortcutBindings,
                                registrationErrors: model.hotKeyRegistrationErrors)
    }

    // MARK: - 快捷键

    /// 系统 → 快捷键. Every bindable action, as one card per block.
    ///
    /// The page keeps the app's three-column shape: the middle column lists the
    /// four blocks (标注工具 / 截图 / 工具 / 应用) and this pane draws the one
    /// it selected. `groupID == PageGroupID.none` draws all four, which is what
    /// an offscreen render and the page's own preview do.
    ///
    /// 2026-10-24 (second pass): the data table is gone. Each block is the same
    /// `GroupHeader` + `GroupSlab` pair 通用 / 外观 / 截图 draw, so 快捷键 now
    /// reads as one of the settings pages rather than as a spreadsheet.
    var hotkeysTab: some View {
        page {
            ForEach(visibleHotKeyGroups) { block in
                hotKeyGroupCard(block)
            }
            HStack {
                hotKeyClearingHint
                Spacer()
                NeutralCapsuleButton(
                    title: "恢复默认快捷键",
                    help: "恢复所有动作的快捷键，保留功能开关和其他设置"
                ) {
                    settings.restoreDefaultHotKeys()
                    model.hotKeySettingsDidChange()
                }
            }
        }
    }

    /// The blocks the right pane draws. The middle column picked one of them;
    /// when the page is rendered with no selection every block is drawn, and a
    /// group id from another page falls back to the same "draw everything"
    /// instead of an empty pane.
    private var visibleHotKeyGroups: [HotKeyGroup] {
        let selected = HotKeyGroup.allCases.filter {
            isSelected(PageGroupID.hotKeyGroup($0))
        }
        return selected.isEmpty ? HotKeyGroup.allCases : selected
    }

    /// The one place the 快捷键 page explains how to leave a slot empty.
    ///
    /// The slot used to carry a visible `×`; the owner asked for the plain
    /// single-label capsule back, so both clearing paths are spelled out here
    /// instead of on every row. Secondary ink, one line, under the last card.
    private var hotKeyClearingHint: some View {
        Text("录制时按 Delete 或右键清除快捷键。")
            .font(.system(size: 11))
            .foregroundStyle(SupportingInk.text)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// One card per block: the same `GroupHeader` + `GroupSlab` pair every other
    /// settings page draws. Rows are separated by `GroupDivider` hairlines —
    /// never by alternating row fills, and never by a caption strip.
    private func hotKeyGroupCard(_ block: HotKeyGroup) -> some View {
        let bindings = shortcutBindings
        let rows = block == .annotationTools ? settings.annotationShortcutRows : block.members
        return group(block.title, footer: hotKeyFooter(block)) {
            ForEach(Array(rows.enumerated()), id: \.element) { index, id in
                if index > 0 { GroupDivider() }
                hotKeyRow(id, among: bindings)
            }
        }
    }

    /// Explain the context in which these shortcuts take effect.
    private func hotKeyFooter(_ block: HotKeyGroup) -> String {
        switch block {
        case .annotationTools:
            "仅在截图时生效。框选前用数字键锁定比例，按 0 解锁。框选后默认按工具栏顺序用 1–9、0 选工具，自定义键位优先。"
        case .capture:
            "全局生效，无需辅助功能权限。"
        case .tools:
            "全局生效。快捷放置窗口可单独使用 Control。"
        case .application:
            "全局生效。"
        }
    }

    /// One block's accent. With the shipped 单色 icons setting the tiles all
    /// turn neutral; in colour mode each card keeps one family instead of
    /// thirty unrelated colours.
    private func hotKeyAccent(_ id: HotKeyBindingID) -> Color {
        switch HotKeyGroup.group(of: id) {
        case .annotationTools: .orange
        case .capture: .green
        case .tools: .indigo
        case .application: .blue
        }
    }

    /// One row: `GroupRow` (icon tile, title, hover wash) with the recorder and
    /// the 默认 capsule in its trailing slot.
    ///
    /// The two trailing cells are the only fixed widths on the row, which is
    /// what keeps the shortcut column aligned even though nothing captions it.
    func hotKeyRow(_ id: HotKeyBindingID, among bindings: [HotKeyBinding]? = nil) -> some View {
        let slot = hotKeySlot(id)
        return GroupRow(
            symbol: slot.id.symbol,
            color: hotKeyAccent(slot.id),
            title: slot.id.title,
            isEnabled: slot.isEnabled
        ) {
            HStack(spacing: HotKeyListMetrics.controlGap) {
                HotKeyRecorderView(
                    keyCode: slot.keyCode,
                    modifiers: slot.modifiers,
                    defaultConfiguration: slot.defaultConfiguration,
                    conflictLabel: conflictLabel(for: slot.id, among: bindings),
                    layoutRevision: shortcutLayoutRevision,
                    isEnabled: slot.isEnabled,
                    showsDefaultButton: false,
                    isAnnotationTool: slot.id.annotationTool != nil,
                    allowsControlOnly: slot.id == .windowPlacement,
                    restoreAnnotationDefault: slot.restoreAnnotationDefault,
                    onChange: { model.hotKeySettingsDidChange() }
                )
                .frame(width: HotKeyListMetrics.shortcutColumn, alignment: .leading)
                .overlay(alignment: .leading) {
                    HotKeyListColumnMarker.anchor(.shortcut)
                }

                NeutralCapsuleButton(
                    title: "默认",
                    height: NeutralControlMetrics.compactHeight,
                    width: HotKeyListMetrics.defaultColumn,
                    help: (slot.id.isGlobal ? slot.defaultConfiguration.isBound : slot.defaultConfiguration.isAnnotationShortcut)
                        ? "恢复默认快捷键（\(slot.defaultConfiguration.displayString)）"
                        : "清除快捷键（这一项没有默认键位）"
                ) {
                    settings.restoreDefaultHotKey(slot.id)
                    model.hotKeySettingsDidChange()
                }
                .overlay(alignment: .leading) {
                    HotKeyListColumnMarker.anchor(.defaultValue)
                }
            }
        }
        .help(slot.id.detail)
    }
}
