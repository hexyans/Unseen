import AppKit
import SwiftUI

/// Manage the images currently pinned onto the screen — as grouped rows, so it
/// matches the rest of the app.
struct PinboardPage: View {
    @Bindable var model: AppModel

    var body: some View {
        HomeDetailPage(header: HomeDetailHeader(title: NavItem.pins.title, symbol: NavItem.pins.symbol)) {
            if model.pinboard.pins.isEmpty {
                emptyState
            } else {
                GroupSlab(footer: "滚轮缩放，Esc 关闭。重开 Unseen 会自动恢复未关闭的钉图。") {
                    ForEach(Array(model.pinboard.pins.enumerated()), id: \.element.id) { index, pin in
                        if index > 0 { GroupDivider() }
                        PinRow(model: model, pin: pin)
                    }
                }

                HStack(spacing: 8) {
                    NeutralCapsuleButton(
                        title: "全部置顶",
                        symbol: "square.3.layers.3d.top.filled",
                        help: "把所有钉图都提到最前面"
                    ) {
                        model.pinboard.bringAllToFront()
                    }
                    NeutralCapsuleButton(
                        title: "全部关闭",
                        ink: .red,
                        help: "关闭屏幕上所有钉图"
                    ) {
                        model.pinboard.unpinAll()
                    }
                }
                .padding(.leading, 4)
            }
        }
    }

    private var emptyState: some View {
        let shortcut = model.settings.pinClipboardHotKeyConfiguration
        return GroupSlab {
            GroupRow(
                symbol: "clock.arrow.circlepath",
                color: SectionPalette.history,
                title: "从历史记录钉图",
                subtitle: "右键点图片，选择「钉在屏幕上」"
            )
            GroupDivider()
            GroupRow(
                symbol: "doc.on.clipboard",
                color: .gray,
                title: "从剪贴板钉图",
                subtitle: shortcut.isBound
                    ? "复制图片后按 \(shortcut.displayString)"
                    : "在「快捷键」中设置「\(HotKeyBindingID.pinClipboard.title)」"
            )
        }
    }
}

/// One pinned image, as a row with a thumbnail.
private struct PinRow: View {
    @Bindable var model: AppModel
    let pin: PinnedImage

    @State private var thumbnail: NSImage?

    var body: some View {
        GroupRow(
            thumbnail: thumbnail,
            color: .orange,
            title: "\(Int(pin.width)) × \(Int(pin.height))",
            subtitle: pin.isVisible
                ? "显示中 · 不透明度 \(Int(pin.opacity * 100))%"
                : "已隐藏 · 不透明度 \(Int(pin.opacity * 100))%"
        ) {
            HStack(spacing: 6) {
                NeutralCapsuleButton(
                    title: pin.isVisible ? "隐藏" : "显示",
                    help: pin.isVisible ? "把这张钉图从屏幕上藏起来" : "重新显示这张钉图"
                ) {
                    model.pinboard.setVisible(pin.id, !pin.isVisible)
                }
                NeutralCapsuleButton(
                    title: "关闭",
                    ink: .red,
                    help: "移除这张钉图"
                ) {
                    model.pinboard.unpin(pin.id)
                }
            }
        }
        .task(id: pin.itemID) {
            guard thumbnail == nil,
                  let data = model.pinboard.imageData(for: pin) else { return }
            thumbnail = NSImage(data: data)
        }
    }
}
