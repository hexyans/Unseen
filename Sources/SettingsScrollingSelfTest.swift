#if UNSEEN_SELFTEST
import AppKit
import SwiftUI

@MainActor
enum SettingsScrollingSelfTest {
    /// Exercise the scroll views from the real pages in a detached host.
    static func run(_ check: (String, Bool) -> Void) async {
        let suite = "UnseenSettingsScrolling-" + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        guard let defaults = UserDefaults(suiteName: suite) else { check("settings scroll: private defaults", false); return }
        let priorHome = ProcessInfo.processInfo.environment["UNSEEN_HOME"]
        setenv("UNSEEN_HOME", directory.path, 1)
        defer {
            defaults.removePersistentDomain(forName: suite)
            if let priorHome { setenv("UNSEEN_HOME", priorHome, 1) } else { unsetenv("UNSEEN_HOME") }
            try? FileManager.default.removeItem(at: directory)
        }
        let settings = AppSettings(defaults: defaults)
        settings.setMenuBarTitle("末项测试", for: .quit)
        let model = AppModel(settings: settings)
        model.stopMonitoring()
        let minimum = MainWindowController.minimumSize
        let padding = 2 * MainColumnMetrics.outerPadding
        let detailWidth = minimum.width - padding - 2 * MainColumnMetrics.gutter - MainColumnMetrics.navigation - MainColumnMetrics.middle
        let detailHeight = NSWindow.contentRect(forFrameRect: CGRect(origin: .zero, size: minimum), styleMask: .titled).height - padding
        let menu = SettingsView(model: model, section: .general, groupID: PageGroupID.menuBar)
        let host = NSHostingView(rootView: AnyView(menu))
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: detailWidth, height: detailHeight)
        // SwiftUI installs the native clip/document geometry when the host has
        // a window. It never needs to be ordered in or made key.
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = host

        func settle() async {
            for _ in 0..<3 {
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
        func scrollView() -> NSScrollView? {
            descendants(NSScrollView.self, in: host).first { scroll in
                guard let doc = scroll.documentView else { return false }
                return !(doc is NSTextView) && doc.bounds.height > scroll.documentVisibleRect.height + 2
            }
        }
        func reachBottom(_ name: String) async -> NSScrollView? {
            await settle()
            guard let scroll = scrollView(), let doc = scroll.documentView else {
                check("settings scroll: \(name) has vertically overflowing content", false)
                return nil
            }
            let initial = scroll.documentVisibleRect
            let fromTop = doc.isFlipped ? initial.minY - doc.bounds.minY : doc.bounds.maxY - initial.maxY
            func lastPoint() -> CGRect {
                CGRect(x: doc.bounds.midX, y: doc.isFlipped ? doc.bounds.maxY - 1 : doc.bounds.minY, width: 1, height: 1)
            }
            // The history list refines its estimated height as lazy rows appear.
            for _ in 0..<4 where !scroll.documentVisibleRect.insetBy(dx: -1, dy: -1).contains(lastPoint()) {
                doc.scrollToVisible(lastPoint())
                await settle()
            }
            let viewport = scroll.documentVisibleRect
            let atBottom = viewport.insetBy(dx: -1, dy: -1).contains(lastPoint())
            if !atBottom || abs(fromTop) > 2 || abs(viewport.midY - initial.midY) <= 2 {
                print("[settings scroll] \(name) began at \(initial), ended at \(viewport), document \(doc.bounds)")
            }
            check("settings scroll: \(name) scrolls continuously from the top to its last row",
                  abs(fromTop) <= 2 && abs(viewport.midY - initial.midY) > 2 && atBottom)
            return scroll
        }
        func usesOverlay(_ scroll: NSScrollView) -> Bool {
            scroll.hasVerticalScroller && scroll.scrollerStyle == .overlay
                && abs(scroll.contentSize.width - scroll.bounds.width) < 1
        }
        if let scroll = await reachBottom("general menu"), let doc = scroll.documentView {
            let lastField = descendants(NSTextField.self, in: doc).first { $0.stringValue == "末项测试" }
            check("settings scroll: the final menu rename control is visible",
                  lastField.map { scroll.documentVisibleRect.contains($0.convert($0.bounds, to: doc)) } == true)
        }
        host.rootView = AnyView(SettingsView(model: model, section: .hotkeys, groupID: PageGroupID.hotKeyGroup(.annotationTools)))
        if let scroll = await reachBottom("annotation shortcuts"), let doc = scroll.documentView {
            let frame = scroll.convert(scroll.bounds, to: host)
            let top = host.isFlipped ? frame.minY : host.bounds.height - frame.maxY
            check("settings scroll: a 32 pt header and 12 pt gap stay above the scrolling rows", top == 44)
            let spots = descendants(HotKeyListColumnMarkerView.self, in: doc).filter { $0.column == .shortcut }
            let positions = spots.map { $0.convert($0.bounds, to: doc).midY }
            let last = doc.isFlipped ? positions.max() : positions.min()
            let viewport = scroll.documentVisibleRect
            check("settings scroll: the last shortcut recorder is reachable in the minimum window",
                  spots.count == HotKeyGroup.annotationTools.members.count && last.map { viewport.minY...viewport.maxY ~= $0 } == true)
        }
        host.rootView = AnyView(SettingsView(model: model, section: .hotkeys, groupID: PageGroupID.hotKeyGroup(.tools)))
        await settle()
        check("settings scroll: selecting a different middle-column group replaces the shortcut rows",
              descendants(HotKeyListColumnMarkerView.self, in: host).filter { $0.column == .shortcut }.count == HotKeyGroup.tools.members.count)

        func usageOffset(_ group: String) async -> CGFloat? {
            host.rootView = AnyView(SettingsView(model: model, section: .usage, groupID: group))
            await settle()
            guard let scroll = scrollView(), let doc = scroll.documentView else { return nil }
            let visible = scroll.documentVisibleRect
            return doc.isFlipped ? visible.minY - doc.bounds.minY : doc.bounds.maxY - visible.maxY
        }

        do {
            let database = try Database(path: model.history.storageURL.path)
            // Shorten the viewport so summary and week can each reach the top.
            window.setContentSize(CGSize(width: detailWidth, height: 240))
            _ = await usageOffset(PageGroupID.usageHeatmap)
            let emptyWeek = await usageOffset(PageGroupID.usageWeek)
            let emptySummary = await usageOffset(PageGroupID.usageSummary)
            check("settings scroll: empty summary returns to the heatmap",
                  (emptyWeek ?? 0) > 10 && abs(emptySummary ?? .infinity) < 2)

            for i in 0..<24 {
                let payload = ClipPayload(kind: .text, text: "Clip \(i)", imagePNG: nil, thumbnailPNG: nil,
                                          fileURLs: [], sourceApp: nil, bundleID: nil)
                _ = try database.upsert(hash: "scroll-fixture-\(i)", payload: payload)
            }
            model.history.reload()
            let summary = await usageOffset(PageGroupID.usageSummary)
            let weekly = await usageOffset(PageGroupID.usageWeek)
            check("settings scroll: populated summary lies between heatmap and week",
                  (summary ?? 0) > 10 && (weekly ?? 0) > (summary ?? 0) + 10)
            let top = await usageOffset(PageGroupID.usageHeatmap)
            check("settings scroll: the heatmap link returns to the first card", abs(top ?? .infinity) < 2)
            window.setContentSize(CGSize(width: detailWidth, height: detailHeight))
            await settle()
            check("settings scroll: usage has a floating vertical scroller", scrollView().map(usesOverlay) == true)
            let lastY = await usageOffset(PageGroupID.usageWeek)
            check("settings scroll: the weekly usage link moves down from the heatmap",
                  (lastY ?? 0) > 10)

            let navigation = NavigationState()
            navigation.item = .history
            window.setContentSize(CGSize(width: MainColumnMetrics.middle, height: detailHeight))
            host.rootView = AnyView(MainView(model: model, navigation: navigation).middleColumn)
            func simulateDeviceChange(_ scroll: NSScrollView) async {
                scroll.scrollerStyle = .legacy
                NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
                await settle()
            }
            if let history = await reachBottom("clipboard history") {
                await simulateDeviceChange(history)
                check("clipboard history: device changes keep the full width", usesOverlay(history))
            }

            // Exercise the real keyboard-selection observer in the full-size quick panel.
            var layout = PanelActionBarLayout()
            window.setContentSize(HistoryPanel.size)
            host.rootView = AnyView(HistoryPanel(model: model, onActionBarLayout: { layout = $0 }))
            if let panel = await reachBottom("quick clipboard") {
                check("quick clipboard: vertical scroller floats over the list", usesOverlay(panel))
                await simulateDeviceChange(panel)
                check("quick clipboard: device changes never reserve a track",
                      usesOverlay(panel) && abs(panel.contentSize.width - host.bounds.width) < 1)
                model.selection.moveSelection(by: 1)
                func nearStart() -> Bool {
                    guard let doc = panel.documentView else { return false }
                    let visible = panel.documentVisibleRect
                    let gap = doc.isFlipped ? visible.minY - doc.bounds.minY : doc.bounds.maxY - visible.maxY
                    return abs(gap) < 2
                }
                for _ in 0..<20 where !nearStart() { await settle() }
                check("quick clipboard: the list follows keyboard selection back to row two",
                      model.selection.selectedIndex == 1 && nearStart())
            }
            let drag = layout.dragArea
            let buttonSize: CGFloat = 32
            check("quick clipboard: four buttons fit with matching 8 pt top and side insets",
                  layout.buttonGroup.width == 4 * buttonSize + 3 * Space.unit + 2 * HomeLayout.plateInset
                    && layout.countCapsule.minX == 8 && layout.buttonGroup.maxX == host.bounds.width - 8
                    && layout.buttonGroup.minY == 8 && layout.countCapsule.minY == 8)
            check("quick clipboard: 32 pt glass capsules leave a clear drag area",
                  layout.countCapsule.height == buttonSize
                    && layout.buttonGroup.height == buttonSize
                    && drag.width > 0 && drag.height == buttonSize
                    && !drag.intersects(layout.countCapsule) && !drag.intersects(layout.buttonGroup))
            var crowded = layout
            crowded.countCapsule.size.width += drag.width
            check("quick clipboard: incomplete or crowded layouts disable dragging",
                  PanelActionBarLayout(buttonGroup: layout.buttonGroup).dragArea.isEmpty && crowded.dragArea.isEmpty)
            model.panelPinned = true
            await settle()
            check("quick clipboard: pinning does not move the drag area", layout.dragArea == drag)
            model.panelPinned = false
        } catch { check("settings scroll: populate the private history", false) }

        let navigation = NavigationState()
        navigation.item = .capture
        navigation.captureTool = .region
        window.setContentSize(CGSize(width: minimum.width, height: detailHeight + padding))
        host.rootView = AnyView(MainView(model: model, navigation: navigation))
        await settle()
        func column(at x: CGFloat) -> NSScrollView? {
            descendants(NSScrollView.self, in: host).first {
                let frame = $0.convert($0.bounds, to: host)
                return frame.minX <= x && x < frame.maxX
            }
        }
        if let sidebar = column(at: MainColumnMetrics.outerPadding + MainColumnMetrics.navigation / 2),
           let detail = column(at: minimum.width - MainColumnMetrics.outerPadding - detailWidth / 2) {
            check("settings scroll: sidebar overlays its scroller without reserving width", usesOverlay(sidebar))
            check("settings scroll: region settings overlay their scroller without reserving width", usesOverlay(detail))

            // Simulate AppKit switching to legacy scrollers when a mouse connects.
            sidebar.scrollerStyle = .legacy
            detail.scrollerStyle = .legacy
            NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            await settle()
            check("settings scroll: both columns keep their overlays after a device change",
                  usesOverlay(sidebar) && usesOverlay(detail))
        } else {
            check("settings scroll: sidebar and region settings have native scroll views", false)
        }
        check("settings scroll: all scrolling took place in a hidden window", !window.isVisible)
    }

    private static func descendants<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        if let match = root as? T { return [match] }
        return root.subviews.flatMap { descendants(type, in: $0) }
    }
}
#endif
