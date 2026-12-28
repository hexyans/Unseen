import AppKit
import SwiftUI

/// A single clipboard row. Shared by the menu bar panel and the main window.
///
/// In the panel a single click copies immediately (speed matters). In the main
/// window a click only selects, and a double click copies — hence the two
/// optional callbacks.
struct ClipRowView: View {
    let model: AppModel
    let item: ClipItem
    let isSelected: Bool
    /// 1…9 in the panel, where the number keys jump straight to a row. `nil`
    /// everywhere else, so the main window does not advertise a shortcut it
    /// does not have.
    var shortcutNumber: Int?
    var onTap: (() -> Void)?
    var onDoubleTap: (() -> Void)?
    /// Only supplied by the panel, where a quick-look overlay makes sense.
    var onPreview: (() -> Void)?
    /// Reports this row's hover state. The panel uses it so ⌘⇧P can pin the row
    /// under the pointer instead of whichever row happens to be selected.
    var onHoverChange: ((Bool) -> Void)?

    /// When the previous tap happened, used to recognise a double click
    /// ourselves. Attaching both `.onTapGesture(count: 2)` and
    /// `.onTapGesture` makes SwiftUI hold the single tap for the system
    /// double-click interval (~0.4 s) before committing the selection, which
    /// is exactly the "click feels stuck" delay.
    @State private var lastTapAt: CFAbsoluteTime = 0

    var body: some View {
        row.onTapGesture(perform: handleTap)
    }

    private func handleTap() {
        let now = CFAbsoluteTimeGetCurrent()
        let isDoubleClick = onDoubleTap != nil
            && lastTapAt > 0
            && now - lastTapAt < NSEvent.doubleClickInterval
        lastTapAt = isDoubleClick ? 0 : now
        if isDoubleClick {
            onDoubleTap?()
        } else if let onTap {
            onTap()
        } else {
            model.activate(item)
        }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: HomeLayout.rowGap) {
            leading

            VStack(alignment: .leading, spacing: Space.unit) {
                Text(item.preview)
                    .font(HomeFont.body.weight(isSelected ? .semibold : .regular))
                    // Selected rows keep primary text: the selection is a
                    // translucent glass wash, not an accent slab.
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: Space.unit) {
                    if item.pinned {
                        Image(systemName: "pin.fill").font(HomeFont.smallIcon)
                    }
                    Text(item.sourceApp ?? "未知来源")
                    Text("·")
                    Text(RelativeTime.string(for: item.updatedAt))
                    if item.copyCount > 0 {
                        Text("·")
                        Text("用过 \(item.copyCount) 次")
                    }
                }
                .font(HomeFont.metadata)
                .foregroundStyle(HomeInk.secondary)
                .lineLimit(1)
            }

            if let shortcutNumber {
                Text("\(shortcutNumber)")
                    .font(HomeFont.caption.weight(.semibold).monospaced())
                    .foregroundStyle(isSelected ? HomeInk.shortcutSelected : HomeInk.shortcutIdle)
                    .frame(width: HomeLayout.glyph, height: HomeLayout.glyph)
                    .background(
                        HomeSurface.control.shape
                            .fill(isSelected ? HomeInk.primaryAction : SelectionStyle.hoverFill)
                    )
                    .help("按 \(shortcutNumber) 复制这一条")
            }
        }
        .padding(Space.xs)
        .background(SelectionBackground(selected: isSelected, cornerRadius: HomeSurface.control.radius))
        .hoverHighlight(isSelected: isSelected, cornerRadius: HomeSurface.control.radius)
        .padding(.horizontal, HomeLayout.plateInset)
        .contentShape(Rectangle())
        .contextMenu { menuItems }
        .onHover { hovering in onHoverChange?(hovering) }
        .help("点击即复制\(model.settings.clipboard.autoPaste ? "并粘贴到上一个 App" : "")")
    }

    @ViewBuilder
    private var leading: some View {
        if item.hasImage {
            ImageThumbnail(model: model, item: item)
        } else {
            HomeSurface.control.shape
                .fill(HomeInk.symbol)
                .frame(width: HomeLayout.thumbnail, height: HomeLayout.thumbnail)
                .overlay(
                    Image(systemName: item.kind.symbolName)
                        .font(HomeFont.body)
                        .foregroundStyle(isSelected ? Color.primary : HomeInk.icon)
                )
        }
    }

    func preview() {
        guard let onPreview, model.selection.select(item) else { return }
        onPreview()
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("复制") { model.copy(item, paste: false) }
        Button(model.settings.clipboard.autoPaste ? "粘贴到当前 App" : "粘贴到当前 App（需在设置中开启）") {
            model.copy(item, paste: true)
        }
        if onPreview != nil {
            Button("预览", action: preview)
        }
        if item.hasImage {
            Button("钉在屏幕上") { model.pinToScreen(item) }
            if model.album.isSavedToPhotos(item) {
                Button("已存入「照片」") {}.disabled(true)
            } else {
                Button("存入「照片」") { model.album.saveToPhotos(item) }
            }
        }

        Divider()

        Button(item.pinned ? "取消固定" : "固定到顶部") { model.history.togglePin(item) }
        if let bundleID = item.bundleID {
            Button("不再记录 \(item.sourceApp ?? bundleID)") { model.ignoreApp(bundleID: bundleID) }
        }

        Divider()

        if !item.fileURLs.isEmpty {
            Button("在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting(item.fileURLs.map { URL(fileURLWithPath: $0) })
            }
        }
        Button("删除", role: .destructive) { model.history.delete(item) }
    }
}

/// Small square thumbnail for image entries, loaded lazily from the database.
struct ImageThumbnail: View {
    let model: AppModel
    let item: ClipItem
    var side: CGFloat = HomeLayout.thumbnail

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                HomeInk.placeholder
            }
        }
        .frame(width: side, height: side)
        .clipShape(HomeSurface.control.shape)
        .overlay(
            HomeSurface.control.shape
                .stroke(HomeInk.thumbnailStroke, lineWidth: HomeLayout.line)
        )
        .task(id: item.id) {
            guard image == nil else { return }
            image = model.history.thumbnailImage(for: item)
        }
    }
}

@MainActor
enum RelativeTime {
    private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    static func string(for date: Date) -> String {
        formatter.localizedString(for: date, relativeTo: Date())
    }
}
