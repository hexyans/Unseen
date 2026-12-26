import AppKit
import SwiftUI

/// Full rendering of one clipboard entry: everything the history list only
/// summarises. Used by the quick-look overlay and the main window detail pane.
struct ClipPreviewView: View {
    @Bindable var model: AppModel
    let item: ClipItem
    /// The overlay is chrome-free; the main window pane draws its own header.
    var showsActions: Bool = true
    /// The space preview floats over arbitrary content, so in dark appearance
    /// it carries the same glass body as the clipboard panel — otherwise its
    /// white header sits directly on whatever window is behind it (over a
    /// bright page it measured ~2.4:1). The main window's pane already sits on
    /// its column, so it leaves this off and keeps its approved look.
    var drawsGlassChrome: Bool = false

    /// The one call site that floats in its own window. Kept as a named seam so
    /// the self test can prove the quick look still asks for the glass body
    /// without constructing an `AppModel`.
    static let quickLookUsesGlassChrome = true

    @State private var image: NSImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsActions {
                Divider()
                PreviewActionBar(model: model, item: item)
            }
        }
        .background {
            if drawsGlassChrome {
                floatingGlassCard
            }
        }
        .task(id: item.id) {
            image = model.history.previewImage(for: item)
        }
        .environment(\.colorScheme, AppearanceRuntime.colorScheme)
    }

    /// The standalone preview shares the clipboard panel's window material.
    private var floatingGlassCard: some View {
        AppBackground(style: model.settings.backgroundStyleValue)
        .clipShape(
            HomeSurface.column.shape
        )
        .overlay {
            if model.settings.backgroundStyleValue == .solid {
                HomeSurface.column.shape
                    .strokeBorder(SelectionStyle.stroke, lineWidth: HomeLayout.line)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: item.kind.symbolName)
                .foregroundStyle(.secondary)
            Text(item.kind.displayName)
                .font(HomeFont.label.weight(.semibold))
            Text("·").foregroundStyle(.tertiary)
            Text(item.sourceApp ?? "未知来源")
                .font(HomeFont.label)
                .foregroundStyle(.secondary)
            Text("·").foregroundStyle(.tertiary)
            Text(RelativeTime.string(for: item.updatedAt))
                .font(HomeFont.label)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(item.byteCountText)
                .font(HomeFont.metadata.monospaced())
                .foregroundStyle(.tertiary)
            if item.pinned {
                Image(systemName: "pin.fill")
                    .font(HomeFont.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if item.hasImage {
            imageContent
        } else if !item.fileURLs.isEmpty {
            fileList
        } else if let text = item.text, !text.isEmpty {
            textContent(text)
        } else {
            Text("（空）")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var imageContent: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    // Define the image edge against the preview material.
                    .clipShape(HomeSurface.control.shape)
                    .overlay(
                        HomeSurface.control.shape.strokeBorder(
                            HomeInk.imageStroke,
                            lineWidth: 1
                        )
                    )
                    // Flatten picture + hairline first, otherwise the shadow
                    // is cast by the unclipped bitmap.
                    .compositingGroup()
                    .shadow(
                        color: HomeInk.imageShadow,
                        radius: 5,
                        x: 0,
                        y: 1
                    )
                    .padding(HomeLayout.plateInset)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // No transparency checkerboard: transparent pixels show the plate, not
        // a grey/white grid.
        .previewSlab()
    }

    private func textContent(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .font(HomeFont.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.md)
        }
        .previewSlab()
    }

    private var fileList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(item.fileURLs, id: \.self) { path in
                    HStack(spacing: HomeLayout.rowGap) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                            .resizable()
                            .frame(width: HomeLayout.fileIcon, height: HomeLayout.fileIcon)
                        VStack(alignment: .leading, spacing: Space.unit) {
                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                .font(HomeFont.label)
                            Text(path)
                                .font(HomeFont.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        NeutralCapsuleButton(
                            title: "显示",
                            symbol: "folder",
                            height: NeutralControlMetrics.compactHeight,
                            help: "在访达里显示这个文件"
                        ) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        }
                    }
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.xs)
                    Divider().padding(.leading, HomeLayout.fileTextStart)
                }
            }
            .padding(.vertical, Space.xs)
        }
        .previewSlab()
    }
}

struct PreviewActionBar: View {
    let model: AppModel
    let item: ClipItem

    var body: some View {
        ViewThatFits(in: .horizontal) {
            buttons(compact: false)
            buttons(compact: true)
        }
    }

    // Preserve every label and hit target. Drop secondary symbols first
    // when the detail pane is too narrow for the full toolbar.
    func buttons(compact: Bool) -> some View {
        HStack(spacing: Space.unit) {
            PreviewActionButton(title: "复制", symbol: "doc.on.doc", compact: compact, emphasized: true) {
                model.copy(item, paste: false)
            }
            PreviewActionButton(title: "粘贴", symbol: compact ? nil : "doc.on.clipboard", compact: compact) {
                model.copy(item, paste: true)
            }
            if item.hasImage {
                Divider().frame(height: HomeLayout.glyph)
                PreviewActionButton(title: "钉在屏幕上", symbol: compact ? nil : "macwindow.on.rectangle", compact: compact) {
                    model.pinToScreen(item)
                }
                if !model.album.isSavedToPhotos(item) {
                    PreviewActionButton(title: "存入照片", symbol: compact ? nil : "photo", compact: compact) {
                        model.album.saveToPhotos(item)
                    }
                }
            }
            Spacer(minLength: Space.unit)
            PreviewActionButton(
                title: item.pinned ? "取消固定" : "固定",
                symbol: item.pinned ? "pin.fill" : "pin",
                compact: compact, emphasized: item.pinned
            ) { model.history.togglePin(item) }
        }
        .padding(HomeLayout.plateInset)
        .homePlate(stroke: SelectionStyle.stroke) { PreviewActionBarSurface() }
        .padding(HomeLayout.columnInset)
    }
}

private struct PreviewActionButton: View {
    let title: String
    let symbol: String?
    let compact: Bool
    var emphasized = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.unit) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(HomeFont.metadata)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(HomeFont.metadata.weight(emphasized ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, compact && !emphasized ? Space.unit : Space.xs)
            .frame(height: HomeLayout.actionHeight)
            .background {
                HomeSurface.control.shape.fill(
                    isHovering ? SelectionStyle.fill : (emphasized ? SelectionStyle.hoverFill : Color.clear)
                )
            }
            .contentShape(HomeSurface.control.shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(SelectionStyle.hoverAnimation) { isHovering = hovering }
        }
    }
}

extension View {
    /// The inset rounded container every preview pane sits in, so the detail
    /// side matches the grouped slabs on the list side.
    func previewSlab() -> some View {
        previewPlate().padding(HomeLayout.columnInset)
    }

    func previewPlate(cornerRadius: CGFloat = HomeSurface.plate.radius) -> some View {
        homePlate(surface: HomeSurface(radius: cornerRadius)) { PreviewPlate() }
    }
}

/// The preview action bar's surface. It is `previewPlate()` — deliberately the
/// same view, not a copy of its colours — so the strip under the buttons and
/// the plate under the picture can never drift apart again. The type exists
/// (instead of the bar calling `PreviewPlate()` inline) so the self test can
/// render the exact surface the bar uses and compare it with the plate.
struct PreviewActionBarSurface: View {
    var body: some View {
        PreviewPlate()
    }
}

/// Backing colour of `previewPlate()`; kept tiny so the two tiers cannot drift.
struct PreviewPlate: View {
    var body: some View {
        if AppearanceRuntime.backgroundStyle == .solid {
            Color(nsColor: WindowMaterialTint.solidColor)
        } else {
            GlassWash.fill(GlassWash.inset)
        }
    }
}
