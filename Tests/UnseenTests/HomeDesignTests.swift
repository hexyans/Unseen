import SwiftUI
import Testing
@testable import Unseen

@MainActor
struct HomeDesignTests {
    @Test func fourPointGridPreservesDetailWidth() {
        for distance in [MainColumnMetrics.outerPadding, MainColumnMetrics.gutter,
                         HomeLayout.columnInset, HomeLayout.plateInset, HomeLayout.rowGap,
                         Space.unit, Space.xs, Space.sm, Space.md, Space.lg, Space.xl, Space.xxl] {
            #expect(distance > 0 && distance.truncatingRemainder(dividingBy: 4) == 0)
        }
        let fixed = MainColumnMetrics.navigation + MainColumnMetrics.middle
            + 2 * (MainColumnMetrics.outerPadding + MainColumnMetrics.gutter)
        #expect(1020 - fixed == 538)
        #expect(MainWindowController.minimumSize.width - fixed == 338)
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

    @Test func filterLabelsFitAtRetentionLimit() {
        let available = MainColumnMetrics.middle - 2 * (HomeLayout.columnInset + Space.unit)
        let share = available / CGFloat(ClipFilter.allCases.count)
        for filter in ClipFilter.allCases {
            for count in [0, 888, 1000, 8888, 18888, 20000] {
                let label = HistoryFilterLabel(title: filter.title, count: count, selected: true)
                let host = NSHostingView(rootView: label.fixedSize())
                #expect(host.fittingSize.width <= share)
            }
        }
    }

    @Test func historyFitsMinimumAndSavedWidths() throws {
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
        let actions = NSHostingView(rootView: PreviewActionBar(model: model, item: item).fixedSize())
        #expect(actions.fittingSize.width <= 338)

        let host = NSHostingView(rootView: MainView(model: model, navigation: navigation))
        for width: CGFloat in [820, 1020] {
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
            #expect(columns.contains { $0.minX == 8 && $0.width == 182 })
            #expect(columns.contains { $0.minX == 202 && $0.width == 260 })
        }
    }
}
