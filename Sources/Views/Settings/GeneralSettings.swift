import AppKit
import SwiftUI

extension SettingsView {
    // MARK: - 通用

    var generalTab: some View {
        GeometryReader { pane in
            page("启动、菜单栏内容、面板行为、钉图手势和偏好备份。") {
                if isSelected(PageGroupID.startup) { generalStartupGroup }
                if isSelected(PageGroupID.menuBar) {
                    menuBarGroup(renameWidth: min(128, max(64, pane.size.width - 210)))
                }
                if isSelected(PageGroupID.generalBehavior) { generalBehaviorGroup }
                if isSelected(PageGroupID.pin) { generalPinGroup }
                if isSelected(PageGroupID.backup) { generalBackupGroup }
            }
        }
    }

    private var generalStartupGroup: some View {
        group("启动") {
            GroupRow(symbol: "power", color: .blue, title: "登录时启动") {
                toggle(binding(\.launchAtLogin))
            }

            GroupDivider()

            GroupRow(symbol: "dock.rectangle", color: .indigo, title: "在 Dock 中显示", subtitle: "关掉就只留菜单栏图标") {
                toggle(Binding(
                    get: { settings.showInDock },
                    set: { settings.showInDock = $0; model.onRequestApplyActivationPolicy?() }
                ))
            }

            GroupDivider()

            GroupRow(symbol: "menubar.rectangle", color: .teal, title: "显示菜单栏图标", subtitle: "点一下就能调出历史面板") {
                toggle(Binding(
                    get: { settings.menuBarIconVisible },
                    set: { settings.menuBarIconVisible = $0; model.onRequestApplyActivationPolicy?() }
                ))
            }
        }
    }

    private func menuBarGroup(renameWidth: CGFloat) -> some View {
        group(
            "菜单栏",
            footer: "勾选决定哪些行出现在状态栏菜单；用左侧把手拖动，或点箭头排序。"
                + "「设置」和「退出」固定显示并固定在最末尾，避免把恢复入口藏掉。改动立即重建菜单。"
                + "铅笔框可改状态栏菜单里的显示名称，留空 = 默认名称；"
                + "只改菜单文字，左侧行标题仍是固定名称，便于排序和隐藏。"
        ) {
            let entries = settings.menuBarOrderValue
            ForEach(Array(entries.enumerated()), id: \.element) { index, entry in
                menuBarRow(entry, renameWidth: renameWidth)
                    .dropDestination(for: String.self) { values, _ in
                        guard let raw = values.first else { return false }
                        moveMenuBarEntry(raw, before: entry)
                        return true
                    }

                if index < entries.count - 1 {
                    GroupDivider()
                }
            }
        }
    }

    private func menuBarRow(_ entry: MenuBarEntry, renameWidth: CGFloat) -> some View {
        let hidden = settings.isMenuBarEntryHidden(entry)
        let movable = settings.menuBarOrderValue.filter { !$0.isPinned }
        let canMoveUp = !entry.isPinned && movable.first != entry
        let canMoveDown = !entry.isPinned && movable.last != entry

        return GroupRow(
            symbol: entry.symbol,
            color: entry.isPinned ? .gray : .teal,
            title: entry.title,
            subtitle: hidden ? "已隐藏 · \(entry.detail)" : entry.detail
        ) {
            HStack(spacing: 6) {
                NeutralInlineTextField(
                    placeholder: entry.title,
                    text: Binding(
                        get: { settings.menuBarCustomTitles[entry.rawValue] ?? "" },
                        set: { settings.setMenuBarTitle($0, for: entry) }
                    ),
                    width: renameWidth,
                    help: "状态栏菜单里显示「\(settings.menuBarTitle(for: entry))」；留空恢复「\(entry.title)」"
                )

                menuBarDragHandle(entry)

                Button {
                    moveMenuBarEntry(entry, offset: -1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.plain)
                .disabled(!canMoveUp)

                Button {
                    moveMenuBarEntry(entry, offset: 1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.plain)
                .disabled(!canMoveDown)

                Group {
                    if entry.isPinned {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9, weight: .semibold))
                            Text("固定")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(.secondary)
                        .help("固定显示，不能隐藏")
                    } else {
                        Toggle("", isOn: Binding(
                            get: { !hidden },
                            set: { settings.setMenuBarEntry(entry, hidden: !$0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(NeutralSwitchStyle())
                        .help(hidden ? "在状态栏菜单中显示" : "从状态栏菜单隐藏")
                    }
                }
                .frame(width: 40, alignment: .trailing)
            }
            .fixedSize()
        }
    }

    @ViewBuilder
    private func menuBarDragHandle(_ entry: MenuBarEntry) -> some View {
        if entry.isPinned {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.quaternary)
                .help("固定项不能拖动")
        } else {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .bold))
                // A drag handle is an affordance, not a separator: `.tertiary`
                // made it vanish into the row on the dark ground.
                .foregroundStyle(SupportingInk.text)
                .help("拖动排序")
                .draggable(entry.rawValue)
                .accessibilityLabel("拖动排序")
        }
    }

    private func moveMenuBarEntry(_ entry: MenuBarEntry, offset: Int) {
        settings.moveMenuBarEntry(entry, offset: offset)
    }

    private func moveMenuBarEntry(_ raw: String, before target: MenuBarEntry) {
        guard let dragged = MenuBarEntry(rawValue: raw) else { return }
        settings.moveMenuBarEntry(dragged, before: target)
    }

    private var generalBehaviorGroup: some View {
        group(
            "面板行为",
            footer: "快捷键走系统 Hot Key API，不需要辅助功能权限；自动粘贴需要辅助功能权限。"
        ) {
            GroupRow(
                symbol: "command",
                color: .indigo,
                title: "启用历史面板快捷键",
                subtitle: "关掉后只能从菜单栏图标打开"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.hotKeyEnabled },
                    set: { settings.shortcuts.hotKeyEnabled = $0; model.hotKeySettingsDidChange() }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "pin.fill",
                color: .pink,
                title: "启用钉图快捷键",
                subtitle: "关掉后仍可从菜单钉住"
            ) {
                toggle(Binding(
                    get: { settings.shortcuts.pinHotKeyEnabled },
                    set: { settings.shortcuts.pinHotKeyEnabled = $0; model.hotKeySettingsDidChange() }
                ))
            }

            GroupDivider()

            GroupRow(
                symbol: "arrow.down.doc",
                color: .green,
                title: "选中后自动粘贴",
                subtitle: model.permissions.accessibilityTrusted
                    ? "已授权辅助功能，回车会直接粘贴到原来的 App"
                    : "需要辅助功能权限；未授权时只复制"
            ) {
                toggle(binding(\.clipboard.autoPaste))
            }

            GroupDivider()

            GroupRow(
                symbol: "timer",
                color: .orange,
                title: "剪贴板监测间隔",
                subtitle: "\(String(format: "%.1f", settings.clipboard.pollInterval)) 秒"
            ) {
                NeutralCapsuleMenu(
                    items: [0.2, 0.4, 0.8, 1.5],
                    selection: binding(\.clipboard.pollInterval),
                    title: { String(format: "%.1f 秒", $0) },
                    width: 92,
                    help: "选择剪贴板监测的轮询间隔"
                )
            }
        }
    }

    private var generalPinGroup: some View {
        group("钉图") {
            GroupRow(symbol: "pin.fill", color: .pink, title: "滚轮缩放钉图") {
                toggle(binding(\.pinboard.scrollZoom))
            }

            GroupDivider()

            GroupRow(
                symbol: "arrow.up.arrow.down",
                color: .pink,
                title: "指针反转",
                subtitle: "上滑放大、下滑缩小（默认下滑放大）"
            ) {
                toggle(binding(\.pinboard.scrollInverted))
            }

            GroupDivider()

            GroupRow(
                symbol: "circle.lefthalf.filled",
                color: .pink,
                title: "⌘ + 滚轮调整钉图不透明度",
                subtitle: "20%–100%，松开 ⌘ 立刻回到缩放"
            ) {
                toggle(binding(\.pinboard.commandScrollOpacity))
            }
        }
    }

    private var generalBackupGroup: some View {
        group("备份 & 恢复", footer: "备份偏好设置以恢复或导入到其他设备。") {
            GroupRow(symbol: "square.and.arrow.up", color: .blue, title: "导出偏好", subtitle: "写出成 plist 备份文件") {
                NeutralCapsuleButton(
                    title: "导出…",
                    symbol: "square.and.arrow.up",
                    help: "把当前偏好设置导出成 plist 文件"
                ) {
                    exportPreferences()
                }
            }

            GroupDivider()

            GroupRow(symbol: "square.and.arrow.down", color: .green, title: "导入偏好") {
                NeutralCapsuleButton(
                    title: "导入…",
                    symbol: "square.and.arrow.down",
                    help: "从 plist 备份文件导入偏好设置"
                ) {
                    importPreferences()
                }
            }

            GroupDivider()

            GroupRow(symbol: "arrow.counterclockwise", color: .red, title: "重置全部设置") {
                NeutralCapsuleButton(
                    title: "重置",
                    ink: .red,
                    help: "把所有偏好设置恢复成出厂值"
                ) {
                    resetPreferences()
                }
            }
        }
    }

    private func exportPreferences() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Unseen-Preferences.plist"
        panel.allowedContentTypes = [.propertyList]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try settings.writePreferences(to: url)
                flash("已导出")
            } catch {
                model.presentError("导出失败：\(error.localizedDescription)")
            }
        }
    }

    private func importPreferences() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try settings.readPreferences(from: url)
                model.preferencesDidChange()
                flash("已导入")
            } catch {
                model.presentError("导入失败：\(error.localizedDescription)")
            }
        }
    }

    private func resetPreferences() {
        settings.resetAll()
        model.preferencesDidChange()
        flash("已重置")
    }
}
