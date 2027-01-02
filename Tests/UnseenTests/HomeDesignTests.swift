import SwiftUI
import Testing
@testable import Unseen

// AppKit layout is synchronous. Run these fixtures one at a time and
// release the main actor between renders so other suites can finish callbacks.
@Suite(.serialized)
@MainActor
struct HomeDesignTests {
    @Test func palettePreservesModeAndOriginalPreferences() {
        for theme in AppAppearanceTheme.allCases {
            #expect(AppAppearanceTheme(mode: theme.mode, palette: theme.palette) == theme)
            #expect(AppAppearanceTheme(rawValue: theme.rawValue) == theme)
            var changed = theme
            changed.palette = .harbor
            #expect(changed.mode == theme.mode)
            changed.mode = .dark
            #expect(changed == .harborDark)
            changed.palette = .standard
            #expect(changed == .dark)
        }
        #expect(AppAppearanceTheme.Mode.allCases.map {
            AppAppearanceTheme(mode: $0, palette: .standard).rawValue
        } == ["system", "light", "dark"])
        #expect(AppAppearanceTheme.Mode.allCases.map {
            AppAppearanceTheme(mode: $0, palette: .harbor).rawValue
        } == ["harborSystem", "harborLight", "harborDark"])
    }

    @Test func themeSurvivesPreferencesBackupAndRelaunch() throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.palette.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let backup = root.appendingPathComponent("appearance.plist")
        #expect(settings.appearanceTheme == .harborDark)
        #expect(defaults.persistentDomain(forName: suite)?[AppSettings.Key.appearanceTheme] == nil)
        for theme in AppAppearanceTheme.allCases {
            var expected = settings.exportPreferences()
            expected[AppSettings.Key.appearanceTheme] = theme.rawValue
            settings.appearanceTheme = theme
            #expect((settings.exportPreferences() as NSDictionary).isEqual(to: expected))
            try settings.writePreferences(to: backup)
            settings.appearanceTheme = theme == .light ? .dark : .light
            try settings.readPreferences(from: backup)
            #expect(settings.appearanceTheme == theme)
            #expect(AppSettings(defaults: defaults).appearanceTheme == theme)
        }
        settings.appearanceTheme = .system
        #expect(AppSettings(defaults: defaults).appearanceTheme == .system)
        settings.resetAll()
        #expect(settings.appearanceTheme == .harborDark)
        #expect(AppSettings(defaults: defaults).appearanceTheme == .harborDark)
    }

    @Test func fourPointGridPreservesDetailWidth() {
        for distance in [MainColumnMetrics.outerPadding, MainColumnMetrics.gutter,
                         HomeLayout.columnInset, HomeLayout.plateInset, HomeLayout.rowGap,
                         Space.unit, Space.xs, Space.sm, Space.md, Space.lg, Space.xl, Space.xxl] {
            #expect(distance > 0 && distance.truncatingRemainder(dividingBy: 4) == 0)
        }
        let fixed = MainColumnMetrics.navigation + MainColumnMetrics.middle
            + 2 * (MainColumnMetrics.outerPadding + MainColumnMetrics.gutter)
        #expect(1020 - fixed == 576)
        #expect(MainWindowController.minimumSize.width - fixed == 376)
    }

    @Test func nestedSurfacesFollowActualInsets() {
        #expect(MainWindowChrome.cornerRadius - MainColumnMetrics.outerPadding == HomeSurface.column.radius)
        #expect(HomeSurface.column.radius - HomeLayout.columnInset == HomeSurface.plate.radius)
        #expect(HomeSurface.plate.radius - HomeLayout.plateInset == HomeSurface.control.radius)
        #expect(HomeSurface.control.radius > 0)
        #expect(HomeSurface.control.inset(by: 100).radius == 0)
        for surface in [HomeSurface.column, .plate, .control] {
            #expect(surface.shape.style == .continuous)
        }
    }

    @Test func filterLabelsFitAtRetentionLimit() async {
        let available = MainColumnMetrics.middle - 2 * (HomeLayout.columnInset + Space.unit)
        let share = available / CGFloat(ClipFilter.allCases.count)
        for filter in ClipFilter.allCases {
            await Task.yield()
            for count in [0, 888, 1000, 8888, 18888, 20000] {
                let label = HistoryFilterLabel(title: filter.title, count: count, selected: true)
                let host = NSHostingView(rootView: label.fixedSize())
                #expect(host.fittingSize.width <= share)
            }
        }
    }

    @Test func filterCountsKeepTheirWidthWhenDigitsChange() {
        func width(_ count: Int) -> CGFloat {
            let label = HistoryFilterLabel(title: "文本", count: count, selected: false)
            return NSHostingView(rootView: label.fixedSize()).fittingSize.width
        }
        #expect(width(111) == width(888))
        #expect(width(11111) == width(18888))
    }

    @Test func sidebarFitsTheFullHistoryCount() {
        let item = NavItem.history
        let count = 20_000
        let row = HomeNavigationRow(
            symbol: item.symbol, title: item.title, selected: true, compact: true, action: {}
        ) {
            Text("\(count)").font(HomeFont.badge)
        }
        let size = NSHostingView(rootView: row.fixedSize()).fittingSize
        #expect(size.width <= MainColumnMetrics.navigation - 2 * HomeLayout.columnInset)
        #expect(size.height == HomeLayout.navigationHeight)
    }

    @Test func compactNavigationAndSelection() async throws {
        let item = NavItem.windowResize
        #expect(item.title == "调整窗口")
        #expect(SettingsSection.windowResize.title == item.title)
        #expect(HotKeyBindingID.windowResize.title == item.title)
        #expect(MenuBarEntry.windowResize.title == item.title)
        let row = HomeNavigationRow(
            symbol: item.symbol, title: item.title, selected: true, compact: true, action: {}
        ) {}
        let host = NSHostingView(rootView: row.fixedSize())
        #expect(host.fittingSize.width <= MainColumnMetrics.navigation - 2 * HomeLayout.columnInset)
        #expect(host.fittingSize.height == 28)

        for scheme in [ColorScheme.light, .dark] {
            await Task.yield()
            func center(selected: Bool, hovered: Bool) throws -> NSColor {
                let view = SelectionBackground(selected: selected, hovered: hovered)
                    .frame(width: 100, height: 28)
                    .background(Color(white: scheme == .light ? 0.91 : 0.12))
                    .accentColor(.blue)
                    .environment(\.colorScheme, scheme)
                let bitmap = NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: view).cgImage))
                let color = try #require(bitmap.colorAt(x: 50, y: 14)?.usingColorSpace(.sRGB))
                return color
            }
            let selected = try center(selected: true, hovered: false)
            let hovered = try center(selected: false, hovered: true)
            let both = try center(selected: true, hovered: true)
            // A blue system accent must not tint the selection.
            #expect(abs(selected.blueComponent - selected.redComponent) < 0.02)
            #expect(abs(selected.greenComponent - selected.redComponent) < 0.02)
            #expect(abs(hovered.blueComponent - hovered.redComponent) < 0.02)
            if scheme == .dark {
                #expect(selected.redComponent > hovered.redComponent)
            } else {
                #expect(selected.redComponent < hovered.redComponent)
            }
            #expect(selected == both)
        }
    }

    @Test func detailHeadersFitTheNarrowestPage() async {
        let available: CGFloat = 376 - 2 * HomeLayout.columnInset
        let pages = SettingsSection.allCases.map { ($0.title, $0.symbol) }
            + [NavItem.album, .pins].map { ($0.title, $0.symbol) }
        for (title, symbol) in pages {
            await Task.yield()
            let header = HomeDetailHeader(title: title, symbol: symbol)
            let size = NSHostingView(rootView: header.fixedSize()).fittingSize
            #expect(size.height == 32)
            #expect(size.width <= available)
        }

        let album = HomeDetailHeader(
            title: NavItem.album.title, symbol: NavItem.album.symbol,
            action: HomeGlassButton(title: "打开照片", symbol: "arrow.up.forward.app") {}
        )
        let albumSize = NSHostingView(rootView: album.fixedSize()).fittingSize
        #expect(albumSize.width <= available)
        #expect(albumSize.height == 32)
    }

    @Test func detailHeaderAndFirstGroupShareColumnInsets() async {
        for width: CGFloat in [376, 576] {
            await Task.yield()
            var header = CGRect.null
            var group = CGRect.null
            let title = HomeDetailHeader(title: "录屏", symbol: "record.circle")
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { header = $0 }
            let page = HomeDetailPage(header: title) {
                GroupSlab { Color.clear.frame(height: 44) }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { group = $0 }
            }
            let host = NSHostingView(rootView: page)
            host.frame = CGRect(x: 0, y: 0, width: width, height: 460)
            host.layoutSubtreeIfNeeded()
            #expect(header == CGRect(x: 8, y: 0, width: width - 16, height: 32))
            #expect(group == CGRect(x: 8, y: 44, width: width - 16, height: 44))
        }
    }

    @Test func detailGroupFooterWrapsAtMinimumWidth() {
        func height(_ footer: String) -> CGFloat {
            let group = GroupSlab(footer: footer) {
                Color.clear.frame(height: 44)
            }
            return NSHostingView(rootView: group.frame(width: 376 - 2 * HomeLayout.columnInset).fixedSize()).fittingSize.height
        }
        #expect(height(String(repeating: "示例说明", count: 20)) > height("示例说明"))
        #expect(height(SettingsView.pinRecoveryNotice) > height("示例说明"))
    }

    @Test func settingsDescriptionsGrowWithoutExpandingCompactRows() {
        func height(_ subtitle: String, adaptive: Bool, width: CGFloat) -> CGFloat {
            let row = GroupRow(symbol: "photo", title: "阴影外观", subtitle: subtitle) {
                Color.clear.frame(width: 130, height: 28)
            }
            .environment(\.usesAdaptiveSettingsRows, adaptive)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            return NSHostingView(rootView: row).fittingSize.height
        }

        let description = "浅色保留 PNG 透明背景，深色使用深灰底"
        let longer = description + "。导出时在图片四周添加阴影。"
        #expect(height(longer, adaptive: true, width: 360) > height(description, adaptive: true, width: 360))
        #expect(height(longer, adaptive: true, width: 360) > height(longer, adaptive: true, width: 560))
        #expect(height(longer, adaptive: false, width: 360) == height("简短说明", adaptive: false, width: 360))
    }

    @Test func detailNoticesDescribeWhichFilesAreAffected() {
        #expect(AlbumPage.importNotice(onlyImages: true).contains("图片"))
        #expect(!AlbumPage.importNotice(onlyImages: true).contains("视频"))
        #expect(AlbumPage.importNotice(onlyImages: false).contains("图片和视频"))
        #expect(SettingsView.pinRecoveryNotice.contains("下次启动时无法恢复"))
        #expect(SettingsView.pinRecoveryNotice.contains("独立钉图不受影响"))
    }

    @Test func textPreviewWrapsAtAReadableWidth() {
        let text = String(repeating: "这是一段用于测试 Unseen 剪贴板长文预览的中英文混排文字。", count: 24)
        func height(_ width: CGFloat) -> CGFloat {
            let view = PreviewText(text: text).frame(width: width).fixedSize(horizontal: false, vertical: true)
            return NSHostingView(rootView: view).fittingSize.height
        }
        // The minimum detail pane, Space preview and saved window all reflow.
        #expect(height(376) > height(480))
        #expect(height(480) > height(576))
        #expect(height(576) > height(680))
        #expect(height(680) == height(1100))
    }

    @Test func previewScrollAreaStaysBetweenGlassControls() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.preview.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(settings: AppSettings(defaults: defaults), storageDirectory: root)
        let text = ClipItem(
            id: 1, kind: .text, text: String(repeating: "合成文本\n", count: 80), fileURLs: [],
            hasImage: false, byteCount: 960, createdAt: .now, updatedAt: .now, pinned: false, copyCount: 0
        )
        var files = text
        files.kind = .files
        files.text = nil
        files.fileURLs = (1...40).map { root.appendingPathComponent("合成文稿-\($0).pdf").path }
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        for item in [text, files] {
            for (showsActions, standalone) in [(true, false), (false, false), (true, true), (false, true)] {
                await Task.yield()
                let preview = ClipPreviewView(
                    model: model, item: item, showsActions: showsActions, drawsGlassChrome: standalone
                )
                let host = NSHostingView(rootView: preview)
                host.frame = CGRect(x: 0, y: 0, width: 376, height: 460)
                host.layoutSubtreeIfNeeded()
                let scroll = try #require(scrollView(in: host))
                let frame = scroll.convert(scroll.bounds, to: host)
                let top = host.isFlipped ? frame.minY : host.bounds.height - frame.maxY
                // MainView insets all three columns. Only the standalone card adds its own outer gaps.
                let barSpace: CGFloat = standalone ? 48 : 40
                #expect(top == barSpace)
                #expect(host.bounds.height - top - frame.height == (showsActions ? barSpace : 0))
            }
        }
    }

    @Test func historyFitsMinimumAndSavedWidths() async throws {
        let root = try makeTestDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "UnseenTests.home.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(settings: AppSettings(defaults: defaults), storageDirectory: root)
        let navigation = NavigationState()
        navigation.item = .history
        let database = try Database(path: model.history.storageURL.path)
        for index in 1...6 {
            try database.upsert(payload: ClipPayload(kind: .text, text: "合成示例文本 \(index)", fileURLs: [], sourceApp: "示例应用"))
        }
        let renderer = ImageRenderer(content: Color.blue.frame(width: 32, height: 32))
        let image = try #require(renderer.cgImage)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        let id = try database.upsert(payload: ClipPayload(kind: .image, imagePNG: png, fileURLs: [], sourceApp: "示例应用"))
        try database.setPinned(id: id, pinned: true)
        model.history.reload()
        let item = try #require(model.selection.selectedItem)
        try #require(item.hasImage && item.pinned)
        var longSource = item
        longSource.sourceApp = String(repeating: "合成应用", count: 20)
        let metadata = PreviewMetadata(item: longSource).frame(width: 352)
        let header = NSHostingView(rootView: metadata.fixedSize())
        #expect(header.fittingSize.height == 32)
        let bar = PreviewActionBar(model: model, item: item)
        let actions = NSHostingView(rootView: bar.buttons(compact: true).fixedSize())
        let regular = NSHostingView(rootView: bar.buttons(compact: false).fixedSize())
        #expect(regular.fittingSize.width <= 538)
        for width: CGFloat in [338, 538] {
            for dark in [true, false] {
                await Task.yield()
                let view = bar.frame(width: width)
                    .environment(\.colorScheme, dark ? .dark : .light)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let cg = try #require(renderer.cgImage)
                #expect(cg.width == Int(width * 2))
                #expect(cg.height == 32 * 2)
            }
        }
        #expect(actions.fittingSize.width <= 338)

        let host = NSHostingView(rootView: MainView(model: model, navigation: navigation))
        for width: CGFloat in [820, 1020] {
            await Task.yield()
            host.frame = CGRect(x: 0, y: 0, width: width, height: 520)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            var columns: [CGRect] = []
            func collectScrollFrames(_ view: NSView) {
                if view is NSScrollView { columns.append(view.convert(view.bounds, to: host)) }
                view.subviews.forEach { collectScrollFrames($0) }
            }
            collectScrollFrames(host)
            #expect(columns.contains { $0.minX == 8 && $0.width == 144 })
            #expect(columns.contains { $0.minX == 164 && $0.width == 260 })
        }
    }

    @Test func floatingGlassCapsuleStaysRestrainedInDarkModes() throws {
        let previousTheme = AppearanceRuntime.theme
        let previousBackground = AppearanceRuntime.backgroundStyle
        let previousGlass = AppearanceRuntime.useGlass
        defer {
            AppearanceRuntime.applyTheme(previousTheme)
            AppearanceRuntime.backgroundStyle = previousBackground
            AppearanceRuntime.useGlass = previousGlass
        }

        let canvasSize = CGSize(width: 220, height: 64)

        func sample(
            theme: AppAppearanceTheme,
            background: AppBackgroundStyle,
            useGlass: Bool
        ) throws -> (canvas: NSColor, interior: NSColor, topBorderMax: CGFloat, bottomBorderMax: CGFloat) {
            AppearanceRuntime.applyTheme(theme)
            AppearanceRuntime.backgroundStyle = background
            AppearanceRuntime.useGlass = useGlass
            let scheme: ColorScheme = theme.mode == .dark ? .dark : .light
            let view = ZStack {
                WindowMaterialTint(style: background)
                Color.clear
                    .frame(width: 180, height: 32)
                    .modifier(FloatingGlassCapsule())
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .environment(\.colorScheme, scheme)
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            host.frame = CGRect(origin: .zero, size: canvasSize)
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scaleX = CGFloat(bitmap.pixelsWide) / canvasSize.width
            let scaleY = CGFloat(bitmap.pixelsHigh) / canvasSize.height

            func color(ptX: CGFloat, ptY: CGFloat) throws -> NSColor {
                let x = min(bitmap.pixelsWide - 1, max(0, Int((ptX * scaleX).rounded())))
                let y = min(bitmap.pixelsHigh - 1, max(0, Int((ptY * scaleY).rounded())))
                return try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            }

            func maxChannel(_ c: NSColor) -> CGFloat {
                max(c.redComponent, max(c.greenComponent, c.blueComponent))
            }

            let midX = canvasSize.width / 2
            let canvas = try color(ptX: 6, ptY: 6)
            let interior = try color(ptX: midX, ptY: canvasSize.height / 2)

            var topBorderMax: CGFloat = 0
            for py in Int(14 * scaleY)...Int(20 * scaleY) {
                let c = try #require(bitmap.colorAt(x: Int(midX * scaleX), y: py)?.usingColorSpace(.sRGB))
                topBorderMax = max(topBorderMax, maxChannel(c))
            }
            var bottomBorderMax: CGFloat = 0
            for py in Int(44 * scaleY)...Int(50 * scaleY) {
                let c = try #require(bitmap.colorAt(x: Int(midX * scaleX), y: py)?.usingColorSpace(.sRGB))
                bottomBorderMax = max(bottomBorderMax, maxChannel(c))
            }
            return (canvas, interior, topBorderMax, bottomBorderMax)
        }

        // 1. Harbor Dark + Solid
        let harborDarkSolid = try sample(theme: .harborDark, background: .solid, useGlass: true)
        #expect(harborDarkSolid.interior.redComponent < 0.16)
        #expect(harborDarkSolid.interior.greenComponent < 0.20)
        #expect(harborDarkSolid.interior.blueComponent < 0.24)
        #expect(harborDarkSolid.interior.blueComponent > harborDarkSolid.canvas.blueComponent + 0.02)
        #expect(harborDarkSolid.topBorderMax < 0.35)
        #expect(harborDarkSolid.bottomBorderMax < 0.35)

        // 2. Standard Dark + Solid
        let standardDarkSolid = try sample(theme: .dark, background: .solid, useGlass: true)
        #expect(max(standardDarkSolid.interior.redComponent,
                    max(standardDarkSolid.interior.greenComponent, standardDarkSolid.interior.blueComponent)) < 0.24)
        #expect(standardDarkSolid.topBorderMax < 0.35)
        #expect(standardDarkSolid.bottomBorderMax < 0.35)

        // 3. Harbor Dark + Translucent (both classic material and glass paths)
        for useGlass in [false, true] {
            let harborDarkTranslucent = try sample(theme: .harborDark, background: .translucent, useGlass: useGlass)
            #expect(max(harborDarkTranslucent.interior.redComponent,
                        max(harborDarkTranslucent.interior.greenComponent, harborDarkTranslucent.interior.blueComponent)) < 0.26)
            #expect(harborDarkTranslucent.topBorderMax < 0.40)
            #expect(harborDarkTranslucent.bottomBorderMax < 0.40)
        }

        // 4. Light modes remain bright
        let harborLightSolid = try sample(theme: .harborLight, background: .solid, useGlass: true)
        #expect(min(harborLightSolid.interior.redComponent,
                    min(harborLightSolid.interior.greenComponent, harborLightSolid.interior.blueComponent)) > 0.85)
        let standardLightSolid = try sample(theme: .light, background: .solid, useGlass: true)
        #expect(min(standardLightSolid.interior.redComponent,
                    min(standardLightSolid.interior.greenComponent, standardLightSolid.interior.blueComponent)) > 0.85)
    }
}
