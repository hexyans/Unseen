import AppKit
import SwiftUI

/// Main window with fixed navigation and list columns and a flexible detail pane.
struct MainView: View {
    @Bindable var model: AppModel
    @Bindable var navigation: NavigationState

    var body: some View {
        let backgroundStyle = model.settings.backgroundStyleValue

        HStack(spacing: MainColumnMetrics.gutter) {
            navColumn
                .frame(width: MainColumnMetrics.navigation)
                .floatingCard(backgroundStyle: backgroundStyle)
            // One middle width for every section (see `MainColumnMetrics`).
            // The *contents* still differ — a clip list, the 截图 mode list or
            // a page's group list — but the card never changes size, so the
            // three-column boundary is identical on every page.
            middleColumn
                .frame(width: MainColumnMetrics.middle)
                .floatingCard(backgroundStyle: backgroundStyle)
            // The detail pane sits directly on the window canvas.
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(MainColumnMetrics.outerPadding)
        // Full-bleed: with `fullSizeContentView` the SwiftUI content starts
        // below the titlebar, so the backdrop must ignore the safe area or the
        // glass would stop short and leave a square-cornered top edge.
        .background {
            AppBackground(style: backgroundStyle)
                .ignoresSafeArea()
        }
        .environment(\.colorScheme, AppearanceRuntime.colorScheme)
    }

    /// The middle column's contents. History and pins list their items;
    /// settings list their groups, and the detail pane draws only the selected
    /// group — so the two columns never show the same rows twice. 快捷键 is no
    /// exception: its middle column lists the four blocks and the right pane
    /// draws the selected one.
    @ViewBuilder
    var middleColumn: some View {
        switch navigation.section {
        case .history, .pins: contentColumn
        // 相册 uses the ordinary three-column shape: the middle column lists
        // 图片库 / 文件夹监听 / 导入行为 and the right pane draws the selected one.
        case .album: albumGroupColumn
        case .capture: captureToolColumn
        case .settings: groupColumn
        }
    }

    // MARK: - Column 1: navigation (icon + label + count, like Surge)

    private var navColumn: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                SettingsScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(NavItem.groups, id: \.0) { header, items in
                            VStack(spacing: 0) {
                                ForEach(items) { item in
                                    navRow(item).id(item)
                                }
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel(Text(header))
                        }
                    }
                    // End the scroll content at the last row so scrollTo reaches the bottom.
                    .padding([.horizontal, .top], HomeLayout.columnInset)
                }
                .onChange(of: navigation.sidebarRevealRequest, initial: true) {
                    proxy.scrollTo(navigation.item)
                }
            }

            VStack(alignment: .leading, spacing: Space.unit) {
                Label("\(model.history.retainedCount) 条", systemImage: "internaldrive")
                if model.pinboard.count > 0 {
                    Label("\(model.pinboard.count) 张钉图", systemImage: "pin")
                }
            }
            .font(HomeFont.caption)
            .foregroundStyle(HomeInk.supporting)
            .padding(.horizontal, Space.md)
            .padding(.top, Space.xs)
            .padding(.bottom, Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func navRow(_ item: NavItem) -> some View {
        let selected = navigation.item == item
        return HomeNavigationRow(
            symbol: item.symbol, title: item.title, selected: selected,
            compact: true,
            tint: AppearanceRuntime.monochromeIcons ? nil : item.color,
            action: { navigation.item = item }
        ) {
            if let badge = navBadge(item) {
                Text("\(badge)")
                    .font(HomeFont.badge)
                    .foregroundStyle(selected ? HomeInk.badge : HomeInk.secondary)
            }
        }
    }

    private func navBadge(_ item: NavItem) -> Int? {
        switch item {
        case .history: model.history.retainedCount
        case .pins: model.pinboard.count
        default: nil
        }
    }

    // MARK: - Column 2 for 工具 → 截图工具: the four modes

    private var captureToolColumn: some View {
        VStack(spacing: 0) {
            HomeColumnHeader(title: "截图模式") {
                Text("\(CaptureToolMode.allCases.count) 种")
            }
            Divider()
            HomeGroupList {
                ForEach(CaptureToolMode.allCases) { tool in
                    let selected = navigation.captureTool == tool
                    HomeNavigationRow(
                        symbol: tool.symbol, title: tool.title, selected: selected,
                        action: { navigation.captureTool = tool }
                    ) {
                        if selected {
                            Image(systemName: "chevron.right")
                                .font(HomeFont.smallIcon.weight(.semibold))
                                .foregroundStyle(HomeInk.secondary)
                        }
                    }
                }
            }
            Divider()

            HStack(alignment: .top, spacing: Space.unit) {
                Image(systemName: "command")
                    .font(HomeFont.smallIcon)
                VStack(alignment: .leading, spacing: Space.unit) {
                    Text("区域 \(model.settings.screenshotHotKeyConfiguration.displayString)")
                    Text("即时窗口 \(model.settings.instantWindowHotKeyConfiguration.displayString)")
                }
                .font(HomeFont.caption)
                Spacer(minLength: 0)
            }
            .foregroundStyle(HomeInk.supporting)
            .padding(.horizontal, Space.sm)
            .padding(.top, Space.xs)
            .padding(.bottom, Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var albumGroupColumn: some View {
        groups(AlbumPageGroup.all, title: "相册", showsCount: true)
    }

    private var groupColumn: some View {
        groups(navigation.settingsSection.pageGroups, title: navigation.item.title)
    }

    private func groups(_ items: [PageGroup], title: String, showsCount: Bool = false) -> some View {
        VStack(spacing: 0) {
            HomeColumnHeader(title: title) {
                if showsCount { Text("\(items.count) 组") }
            }
            Divider()
            HomeGroupList {
                ForEach(items) { group in
                    HomeNavigationRow(
                        symbol: group.symbol, title: group.title,
                        selected: navigation.groupID == group.id,
                        action: { navigation.groupID = group.id }
                    ) {}
                }
            }
        }
    }

    // MARK: - Column 2: header + search + segments + list

    private var contentColumn: some View {
        @Bindable var selection = model.selection
        return VStack(spacing: 0) {
            contentHeader

            if navigation.section == .history {
                VStack(spacing: Space.xs) {
                    CapsuleSearchField(
                        placeholder: "搜索历史…",
                        text: $selection.searchText,
                        shortcutHint: "⌘K"
                    )
                    SegmentedPillBar(
                        items: ClipFilter.allCases,
                        selection: $selection.filter,
                        title: \.title,
                        count: { model.selection.count(for: $0) }
                    )
                }
                .padding([.horizontal, .bottom], HomeLayout.columnInset)
                .frame(maxWidth: .infinity, alignment: .center)
            }

            Divider()
            list
        }
    }

    /// Title plus capsule actions, the toolbar shape from the reference.
    private var contentHeader: some View {
        HomeColumnHeader(title: navigation.item.title) {
            if navigation.section == .pins, !model.pinboard.pins.isEmpty {
                CapsuleToolbarButton(symbol: "square.3.layers.3d.top.filled", help: "全部置顶") {
                    model.pinboard.bringAllToFront()
                }
            }
        }
    }

    // MARK: - Column 2 content

    @ViewBuilder
    private var list: some View {
        switch navigation.section {
        case .history: historyList
        case .pins: pinList
        case .album: EmptyView()   // no list column: the grid fills the pane
        case .capture: EmptyView()
        case .settings: EmptyView()
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if model.selection.filteredItems.isEmpty && model.selection.isSearching {
            ProgressView("正在搜索历史…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.selection.filteredItems.isEmpty {
            columnPlaceholder(
                symbol: model.selection.searchText.isEmpty ? "doc.on.clipboard" : "magnifyingglass",
                title: model.selection.searchText.isEmpty ? "还没有记录" : "没有匹配的记录"
            )
        } else {
            // No ScrollViewReader: the only thing that changes the selection in
            // this window is a click on a row that is already visible, so
            // scrolling it to the centre would just animate the list under the
            // pointer.
            SettingsScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.selection.filteredItems.enumerated()), id: \.element.id) { index, item in
                        ClipRowView(
                            model: model,
                            item: item,
                            isSelected: index == model.selection.selectedIndex,
                            onTap: { model.selection.select(item) },
                            onDoubleTap: { model.activate(item) }
                        )
                        .id(item.id)
                        if index < model.selection.filteredItems.count - 1 {
                            Rectangle()
                                .fill(SelectionStyle.stroke)
                                .frame(height: HomeLayout.line)
                                .padding(.leading, HomeLayout.historyTextStart)
                        }
                    }
                    if model.selection.hasMore {
                        Color.clear.frame(height: 1)
                            .onAppear { model.selection.loadMore() }
                    }
                }
                .padding(.vertical, HomeLayout.plateInset)
                .homePlate(stroke: model.settings.backgroundStyleValue == .solid ? HomeInk.plateStroke : .clear) {
                    GlassWash.fill(GlassWash.inset)
                }
                .padding(HomeLayout.columnInset)
            }
        }
    }

    private var pinList: some View {
        Group {
            if model.pinboard.pins.isEmpty {
                columnPlaceholder(symbol: "pin", title: "还没有钉图", subtitle: "选中图片按 ⌘P 钉在屏幕上")
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.pinboard.pins) { pin in
                            SidebarPinRow(model: model, pin: pin)
                        }
                    }
                    .padding(.vertical, Space.unit)
                }
            }
        }
    }

    private func columnPlaceholder(symbol: String, title: String, subtitle: String? = nil) -> some View {
        VStack(spacing: Space.xs) {
            Spacer(minLength: 0)
            Image(systemName: symbol).font(HomeFont.emptyState).foregroundStyle(HomeInk.hint)
            Text(title).font(HomeFont.body).foregroundStyle(HomeInk.secondary)
            if let subtitle {
                Text(subtitle).font(HomeFont.metadata).foregroundStyle(HomeInk.hint)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        switch navigation.section {
        case .history:
            if let item = model.selection.selectedItem {
                ClipPreviewView(model: model, item: item)
            } else {
                detailPlaceholder("选中左侧任意一条查看预览")
            }
        case .pins:
            PinboardPage(model: model)
        case .album:
            AlbumPage(model: model, groupID: $navigation.groupID)
        case .capture:
            // Show every settings group for the capture mode selected in the middle column.
            SettingsView(
                model: model,
                section: navigation.captureTool.settingsSection
            )
        case .settings:
            // The middle column lists this page's groups (on 快捷键, its four
            // shortcut blocks) and the right pane draws the selected one.
            SettingsView(
                model: model,
                section: navigation.settingsSection,
                groupID: navigation.groupID
            )
        }
    }

    private func detailPlaceholder(_ text: String) -> some View {
        VStack(spacing: Space.xs) {
            Image(systemName: "rectangle.on.rectangle")
                .font(HomeFont.emptyState)
                .foregroundStyle(HomeInk.hint)
            Text(text).foregroundStyle(HomeInk.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Compact pinned-image row for the column.
private struct SidebarPinRow: View {
    @Bindable var model: AppModel
    let pin: PinnedImage

    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(spacing: Space.xs) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    HomeInk.pinPlaceholder
                }
            }
            .frame(width: HomeLayout.pinThumbnail, height: HomeLayout.pinThumbnail)
            .clipShape(HomeSurface.plate.shape)

            VStack(alignment: .leading, spacing: Space.unit) {
                Text("\(Int(pin.width)) × \(Int(pin.height))")
                    .font(HomeFont.pinTitle)
                Text(pin.isVisible ? "显示中 · \(Int(pin.opacity * 100))%" : "已隐藏")
                    .font(HomeFont.pinDetail)
                    .foregroundStyle(HomeInk.secondary)
            }
            Spacer(minLength: Space.xs)
            Button {
                model.pinboard.setVisible(pin.id, !pin.isVisible)
            } label: {
                Image(systemName: pin.isVisible ? "eye.slash" : "eye").font(HomeFont.metadata)
            }
            .buttonStyle(.plain)
            Button {
                model.pinboard.unpin(pin.id)
            } label: {
                Image(systemName: "xmark").font(HomeFont.metadata)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .task(id: pin.itemID) {
            guard thumbnail == nil, let data = model.pinboard.imageData(for: pin) else { return }
            thumbnail = NSImage(data: data)
        }
    }
}
