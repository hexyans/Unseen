import AppKit
import SwiftUI

/// Measured frames of the two groups in the action row, in the row's top-left
/// coordinate space.
///
/// The window-drag strip is the blank gap between them. Measuring the real
/// layout instead of hard-coding an x-range means the strip keeps its distance
/// when the count grows a digit (which widens the left capsule) or a button
/// changes its symbol width.
struct PanelActionBarLayout: Equatable {
    var countCapsule: CGRect = .zero
    var buttonGroup: CGRect = .zero

    /// Keep the AppKit drag strip between the two measured groups.
    var dragArea: CGRect {
        let left = countCapsule.maxX + Space.xs
        let right = buttonGroup.minX - Space.xs
        let top = max(countCapsule.minY, buttonGroup.minY)
        let bottom = min(countCapsule.maxY, buttonGroup.maxY)
        guard right > left, bottom > top else { return .zero }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

struct HistoryPanel: View {
    static let size = CGSize(width: 420, height: 560)
    /// Named space used to report the action row's geometry.
    private static let actionBarSpace = "clipboard-panel-action-bar"

    @Bindable var model: AppModel
    /// Supplied by the panel controller so Space can open the quick-look overlay.
    var onPreview: (() -> Void)?
    /// Supplied by the panel controller so it can place its drag strip in the
    /// measured blank middle of the action row.
    var onActionBarLayout: (@MainActor (PanelActionBarLayout) -> Void)?
    /// Supplied by the panel controller. Reports which row the pointer is over
    /// so ⌘⇧P can pin the hovered row; `nil` means the pointer is off the list.
    var onHoverRow: (@MainActor (Int64?) -> Void)?
    @FocusState private var searchFocused: Bool

    @State private var countCapsuleFrame: CGRect = .zero
    @State private var buttonGroupFrame: CGRect = .zero
    @State private var hoveredRowItemID: Int64?

    var body: some View {
        VStack(spacing: 0) {
            actionBar
            searchBar
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            AppBackground(style: model.settings.backgroundStyleValue)
                .allowsHitTesting(false)
        }
        .clipShape(HomeSurface.window.shape)
        .overlay {
            if model.settings.backgroundStyleValue == .solid {
                HomeSurface.window.shape
                    .strokeBorder(SelectionStyle.stroke, lineWidth: HomeLayout.line)
                    .allowsHitTesting(false)
            }
        }
        .onAppear { searchFocused = true }
        .alert(
            "出错了",
            isPresented: Binding(
                get: { model.lastError != nil },
                set: { if !$0 { model.dismissError() } }
            ),
            actions: { Button("好") { model.dismissError() } },
            message: { Text(model.lastError ?? "") }
        )
        .environment(\.colorScheme, AppearanceRuntime.colorScheme)
    }

    // MARK: - Actions

    private var actionBar: some View {
        HStack(spacing: Space.unit) {
            countCapsule
                .background {
                    ActionBarFrameReader(space: Self.actionBarSpace) { frame in
                        guard frame != countCapsuleFrame else { return }
                        countCapsuleFrame = frame
                        publishActionBarLayout()
                    }
                }

            Spacer(minLength: Space.xs)

            HStack(spacing: Space.unit) {
                PanelActionButton(
                    symbol: model.panelPinned ? "pin.fill" : "pin",
                    help: model.panelPinned ? "取消钉住（失焦后自动关闭）" : "钉住面板（切换 App 时不关闭）",
                    active: model.panelPinned
                ) {
                    model.panelPinned.toggle()
                }
                PanelActionButton(symbol: "camera.viewfinder", help: "截图（区域）") {
                    model.onRequestCapture?(.region)
                }
                PanelActionButton(symbol: "macwindow", help: "打开主窗口") {
                    model.onRequestMainWindow?()
                }
                PanelActionButton(symbol: "power", help: "退出") {
                    model.onRequestQuit?()
                }
            }
            .padding(.horizontal, HomeLayout.plateInset)
            .modifier(FloatingGlassCapsule())
            .background {
                ActionBarFrameReader(space: Self.actionBarSpace) { frame in
                    guard frame != buttonGroupFrame else { return }
                    buttonGroupFrame = frame
                    publishActionBarLayout()
                }
            }
        }
        .padding(HomeLayout.columnInset)
        .coordinateSpace(.named(Self.actionBarSpace))
        // The blank stretches of this row drag the panel; the buttons on top
        // still receive their own clicks.
        .background(WindowDragArea())
    }

    private var countCapsule: some View {
        HStack(spacing: Space.xs) {
            Text("剪贴板")
                .font(HomeFont.label.weight(.semibold))
            Text("\(model.history.retainedCount) 条")
                .font(HomeFont.metadata.monospacedDigit())
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, Space.sm)
        .frame(height: HomeLayout.capsuleHeight)
        .modifier(FloatingGlassCapsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("剪贴板 \(model.history.retainedCount) 条")
    }

    /// Hands the measured action-row geometry to `PanelController`.
    private func publishActionBarLayout() {
        onActionBarLayout?(
            PanelActionBarLayout(
                countCapsule: countCapsuleFrame,
                buttonGroup: buttonGroupFrame
            )
        )
    }

    /// Records the row under the pointer. A fast move from row A to row B can
    /// deliver B's "enter" before A's "exit"; the `rowID` check stops that late
    /// exit from clearing B.
    private func setHoveredRow(_ id: Int64?, for rowID: Int64) {
        if id == nil, hoveredRowItemID != rowID { return }
        guard hoveredRowItemID != id else { return }
        hoveredRowItemID = id
        onHoverRow?(id)
    }

    // MARK: - Sections

    private var searchBar: some View {
        @Bindable var selection = model.selection
        return HStack(spacing: Space.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(HomeInk.icon)
            TextField("搜索历史…", text: $selection.searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
            if !model.selection.searchText.isEmpty {
                Button {
                    model.selection.searchText = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(HomeInk.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
    }

    @ViewBuilder
    private var content: some View {
        if model.selection.filteredItems.isEmpty && model.selection.isSearching {
            ProgressView("正在搜索历史…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.selection.filteredItems.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                SettingsScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.selection.filteredItems.enumerated()), id: \.element.id) { index, item in
                            ClipRowView(
                                model: model,
                                item: item,
                                isSelected: index == model.selection.selectedIndex,
                                shortcutNumber: index < 9 ? index + 1 : nil,
                                onPreview: onPreview,
                                onHoverChange: { hovering in
                                    setHoveredRow(hovering ? item.id : nil, for: item.id)
                                }
                            )
                            .id(item.id)
                            if index < model.selection.filteredItems.count - 1 {
                                Divider().padding(.leading, HomeLayout.historyTextStart)
                            }
                        }
                        if model.selection.hasMore {
                            Color.clear.frame(height: 1)
                                .onAppear { model.selection.loadMore() }
                        }
                    }
                }
                .onChange(of: model.selection.selectedIndex) { _, _ in
                    guard let id = model.selection.selectedItem?.id else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: Space.xs) {
            Spacer()
            Image(systemName: model.selection.searchText.isEmpty ? "doc.on.clipboard" : "magnifyingglass")
                .font(.system(size: 28))
                .foregroundStyle(HomeInk.hint)
            Text(model.selection.searchText.isEmpty ? "还没有记录，复制点什么试试" : "没有匹配的记录")
                .foregroundStyle(HomeInk.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: Space.xs) {
            Text("\(model.history.retainedCount) 条")
                .font(.caption)
                .foregroundStyle(HomeInk.secondary)

            Spacer()

            // ⌘P is kept as the "selected row" shortcut for muscle memory;
            // ⌘⇧P pins whatever row is under the pointer. The hint only names
            // shortcuts that actually do something here.
            Text("1–9 复制 · ⌘1–9 粘贴 · 空格预览 · ⌘P / ⌘⇧P 钉图")
                .font(.caption2)
                // Keyboard help is not decoration: at `.tertiary` it sat at
                // ~2.3:1 on the panel ground and disappeared first.
                .foregroundStyle(HomeInk.supporting)

            Spacer()

        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
    }
}

private struct PanelActionButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(HomeFont.body.weight(.medium))
                .foregroundStyle(.primary)
                .frame(width: HomeLayout.capsuleHeight, height: HomeLayout.capsuleHeight)
                .background {
                    SelectionBackground(selected: active, hovered: hovering,
                                        cornerRadius: HomeLayout.capsuleHeight / 2 - HomeLayout.plateInset)
                        .padding(HomeLayout.plateInset)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(SelectionStyle.hoverAnimation) { hovering = inside }
        }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Reports the host view's frame in a named coordinate space, once on appear
/// and again whenever the layout changes (e.g. the entry count grows a digit).
private struct ActionBarFrameReader: View {
    let space: String
    let onFrame: @MainActor (CGRect) -> Void

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(space))
            Color.clear
                .onAppear { onFrame(frame) }
                .onChange(of: frame) { _, newFrame in onFrame(newFrame) }
        }
    }
}
