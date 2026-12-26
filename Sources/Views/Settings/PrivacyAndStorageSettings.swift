import AppKit
import SwiftUI

extension SettingsView {
    // MARK: - 隐私

    var privacyTab: some View {
        page(isSelected(PageGroupID.privacyScreen) ? "用壁纸遮挡所有屏幕，后台任务继续运行。" : "哪些内容不进入历史记录。") {
            if isSelected(PageGroupID.privacyScreen) { privacyScreenGroups }
            if isSelected(PageGroupID.privacyFilter) { privacyFilterGroup }
            if isSelected(PageGroupID.privacyIgnore) { privacyIgnoreGroup }
        }
    }

    private var privacyFilterGroup: some View {
        group(
            "过滤规则",
            footer: "密码管理器若遵循 nspasteboard 约定，会主动打上 ConcealedType 标记，从而不会被记录。"
        ) {
            GroupRow(
                symbol: "eye.slash",
                color: .orange,
                title: "忽略标记为「临时/隐藏」的剪贴板内容"
            ) {
                toggle(binding(\.clipboard.ignoreConcealed))
            }

            GroupDivider()

            GroupRow(
                symbol: "lock.fill",
                color: .blue,
                title: "始终忽略已知密码管理器",
                subtitle: "1Password、Bitwarden 等默认不记录"
            ) {
                toggle(binding(\.clipboard.ignorePasswordManagers))
            }
        }
    }

    private var privacyIgnoreGroup: some View {
        group("永不记录的应用", footer: "名单里的 App 复制的内容永远不会进历史。") {
            if settings.clipboard.ignoredBundleIDs.isEmpty {
                GroupRow(symbol: "checkmark.circle", color: .green, title: "（空）", subtitle: "还没有例外应用")
            } else {
                ForEach(Array(settings.clipboard.ignoredBundleIDs.sorted().enumerated()), id: \.element) { index, bundleID in
                    GroupRow(symbol: "hand.raised.slash.fill", color: .red, title: bundleID) {
                        Button {
                            model.unignoreApp(bundleID: bundleID)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                        .help("从忽略名单里移除")
                    }
                    .lineLimit(2)
                    .help(bundleID)

                    if index < settings.clipboard.ignoredBundleIDs.count - 1 {
                        GroupDivider()
                    }
                }
            }

            GroupDivider()

            GroupRow(symbol: "plus.circle.fill", color: .blue, title: "添加 Bundle ID", subtitle: "com.example.app") {
                HStack(spacing: 6) {
                    TextField("Bundle ID", text: $newBundleID)
                        .font(.system(size: 11))
                        .neutralCapsuleField(width: 180)
                    NeutralCapsuleButton(
                        title: "添加",
                        help: "把填写的 Bundle ID 加进忽略名单",
                        isEnabled: !newBundleID.trimmingCharacters(in: .whitespaces).isEmpty
                    ) {
                        model.ignoreApp(bundleID: newBundleID.trimmingCharacters(in: .whitespaces))
                        newBundleID = ""
                    }
                }
            }

            GroupDivider()

            GroupRow(
                symbol: "macwindow.on.rectangle",
                color: .purple,
                title: "把当前最前台 App 加入忽略名单"
            ) {
                NeutralCapsuleButton(
                    title: "加入",
                    help: "把当前最前台 App 的 Bundle ID 加进忽略名单"
                ) {
                    if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                       id != Bundle.main.bundleIdentifier {
                        model.ignoreApp(bundleID: id)
                    }
                }
            }
        }
    }

    // MARK: - 存储

    var storageTab: some View {
        page("历史记录的保留策略、图片上限和数据库位置。") {
            if isSelected(PageGroupID.storageRetention) { storageRetentionGroup }
            if isSelected(PageGroupID.storageDatabase) { storageDatabaseGroup }
        }
    }

    private var storageRetentionGroup: some View {
        group("保留策略", footer: "已固定或被钉图的记录不会被清理。") {
            GroupRow(symbol: "tray.full.fill", color: .blue, title: "最多保留", subtitle: "超出上限后从最旧的开始丢") {
                NeutralStepper(
                    value: Binding(
                        get: { settings.clipboard.maxItems },
                        set: { settings.clipboard.maxItems = $0; model.settingsDidChange() }
                    ),
                    range: 50...20_000,
                    step: 50,
                    width: 104,
                    help: "最多保留多少条历史记录（50–20000，每步 50）"
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "clock.arrow.circlepath",
                color: .orange,
                title: "自动清理",
                subtitle: settings.clipboard.retentionDays == 0 ? "永不按时间清理" : "超过 \(settings.clipboard.retentionDays) 天后清理"
            ) {
                NeutralCapsuleMenu(
                    items: [0, 7, 30, 90, 365],
                    selection: Binding(
                        get: { settings.clipboard.retentionDays },
                        set: { settings.clipboard.retentionDays = $0; model.settingsDidChange() }
                    ),
                    title: { $0 == 0 ? "永不" : "\($0) 天" },
                    width: 100,
                    help: "选择历史记录保留多少天后自动清理"
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "photo",
                color: .green,
                title: "记录图片",
                subtitle: "关掉后只收集文字"
            ) {
                toggle(binding(\.clipboard.captureImages))
            }

            GroupDivider()

            GroupRow(
                symbol: "arrow.up.left.and.arrow.down.right",
                color: .purple,
                title: "单张图片上限",
                subtitle: "更大的图片直接跳过，避免数据库膨胀"
            ) {
                NeutralCapsuleMenu(
                    items: [2, 4, 8, 16, 32].map { $0 * 1024 * 1024 },
                    selection: binding(\.clipboard.maxImageBytes),
                    title: { "\($0 / (1024 * 1024)) MB" },
                    width: 92,
                    help: "选择单张图片的体积上限"
                )
            }
        }
    }

    private var storageDatabaseGroup: some View {
        group(
            "数据库",
            footer: "当前共 \(model.history.totalCount) 条记录，\(model.pinboard.count) 张钉图。"
        ) {
            // `.textSelection` so the path can still be copied out by hand —
            // GroupRow has no dedicated selectable slot.
            GroupRow(symbol: "internaldrive.fill", color: .gray, title: "位置", value: model.history.storageURL.path)
                .textSelection(.enabled)
                .help(model.history.storageURL.path)

            GroupDivider()

            GroupRow(symbol: "folder.fill", color: .blue, title: "在访达中显示") {
                NeutralCapsuleButton(
                    title: "显示",
                    symbol: "folder",
                    help: "在访达里打开数据库所在的文件夹"
                ) {
                    model.revealStorageInFinder()
                }
            }

            GroupDivider()

            GroupRow(symbol: "trash", color: .orange, title: "清空（保留固定项）") {
                NeutralCapsuleButton(
                    title: "清空",
                    ink: .red,
                    help: "删掉历史记录，保留固定项和钉图"
                ) {
                    model.history.clearHistory(keepingPinned: true)
                }
            }

            GroupDivider()

            GroupRow(symbol: "trash.fill", color: .red, title: "全部清空", subtitle: "连固定项和钉图一起删掉") {
                NeutralCapsuleButton(
                    title: "全部清空",
                    ink: .red,
                    help: "连固定项和钉图一起删掉"
                ) {
                    model.history.clearHistory(keepingPinned: false)
                }
            }
        }
    }
}
