import AppKit
import SwiftUI

/// Full rendering of one clipboard entry: everything the history list only
/// summarises. Used by the quick-look overlay and the main window detail pane.
struct ClipPreviewView: View {
    @Bindable var model: AppModel
    let item: ClipItem
    /// Hiding the actions gives the entire lower edge back to the content.
    var showsActions: Bool = true
    /// The space preview floats over arbitrary content, so in dark appearance
    /// it carries the same glass body as the clipboard panel — otherwise its
    /// white header sits directly on whatever window is behind it (over a
    /// bright page it measured ~2.4:1). The main pane uses the window canvas.
    var drawsGlassChrome: Bool = false

    /// The one call site that floats in its own window. Kept as a named seam so
    /// the self test can prove the quick look still asks for the glass body
    /// without constructing an `AppModel`.
    static let quickLookUsesGlassChrome = true

    @State private var image: NSImage?
    var body: some View {
        // Keep the glass clear of scrolling text and interactive file rows.
        // The main window already insets all three columns from the top.
        VStack(spacing: 0) {
            PreviewMetadata(item: item)
                .padding(.top, drawsGlassChrome ? HomeLayout.columnInset : 0)
                .padding(.bottom, HomeLayout.columnInset)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsActions {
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
    }

    private func textContent(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .font(HomeFont.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.md)
        }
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
    }
}

struct PreviewMetadata: View {
    let item: ClipItem

    var body: some View {
        HStack(spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Image(systemName: item.kind.symbolName)
                    .foregroundStyle(.secondary)
                Text(item.kind.displayName)
                    .font(HomeFont.label.weight(.semibold))
                    .fixedSize()
                Divider().frame(height: HomeLayout.glyph)
                Text(item.sourceApp ?? "未知来源")
                    .font(HomeFont.label)
                    .truncationMode(.middle)
                    .help(item.sourceApp ?? "未知来源")
                Text(RelativeTime.string(for: item.updatedAt))
                    .font(HomeFont.metadata)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .padding(.horizontal, Space.sm)
            .frame(height: HomeLayout.capsuleHeight)
            .modifier(FloatingGlassCapsule())

            Spacer(minLength: 0)

            HStack(spacing: Space.xs) {
                Text(item.byteCountText)
                    .font(HomeFont.metadata.monospaced())
                if item.pinned {
                    Image(systemName: "pin.fill")
                        .font(HomeFont.caption)
                        .accessibilityLabel("已固定")
                }
            }
            .fixedSize()
            .padding(.horizontal, Space.sm)
            .frame(height: HomeLayout.capsuleHeight)
            .modifier(FloatingGlassCapsule())
        }
        .lineLimit(1)
        .padding(.horizontal, HomeLayout.columnInset)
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
            Divider().frame(height: HomeLayout.glyph)
            PreviewActionButton(
                title: item.pinned ? "取消固定" : "固定",
                symbol: item.pinned ? "pin.fill" : "pin",
                compact: compact, emphasized: item.pinned
            ) { model.history.togglePin(item) }
        }
        .padding(.horizontal, HomeLayout.plateInset)
        .modifier(FloatingGlassCapsule())
        .fixedSize(horizontal: true, vertical: false)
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
            .frame(height: HomeLayout.capsuleHeight)
            .background {
                Capsule(style: .continuous).fill(
                    isHovering ? SelectionStyle.fill : (emphasized ? SelectionStyle.hoverFill : Color.clear)
                )
                .padding(.vertical, HomeLayout.plateInset)
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(SelectionStyle.hoverAnimation) { isHovering = hovering }
        }
    }
}

extension View {
    func previewPlate(cornerRadius: CGFloat = HomeSurface.plate.radius) -> some View {
        homePlate(surface: HomeSurface(radius: cornerRadius)) { GlassCapsuleTint() }
    }
}
