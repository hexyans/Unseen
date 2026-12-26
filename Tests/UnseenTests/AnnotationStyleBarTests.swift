import AppKit
import Testing
@testable import Unseen

@MainActor
struct AnnotationStyleBarTests {
    @Test func toolChangesKeepThePrimaryFixedAndFitTheVisibleControls() throws {
        let toolbar = CaptureToolbarView(offscreen: true)
        toolbar.onPrivacyScan = {}
        let primary = try #require(toolbar.subviews.compactMap { $0 as? CaptureToolbarPlate }.first)
        let selection = CGRect(x: 300, y: 300, width: 400, height: 200)
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
        func arrange() {
            toolbar.frame = toolbar.placement(for: selection, screenBounds: screen)
            toolbar.layoutSubtreeIfNeeded()
        }
        arrange()
        let original = primary.frame.offsetBy(dx: toolbar.frame.minX, dy: toolbar.frame.minY)
        var widths: [AnnotationTool: CGFloat] = [:]
        for tool in AnnotationTool.allCases where tool.supportsStyle {
            toolbar.setCurrentTool(tool)
            toolbar.setAnnotationStyle(.defaultStyle(for: tool))
            arrange()
            let bar = try #require(toolbar.styleBar)
            widths[tool] = bar.frame.width
            #expect(primary.frame.offsetBy(dx: toolbar.frame.minX, dy: toolbar.frame.minY) == original)
            #expect(bar.frame.height == primary.frame.height)
            #expect(bar.frame.midX == primary.frame.midX)
            #expect(bar.frame.width < primary.frame.width, "\(tool) should fit its controls")
            #expect(!toolbar.containsControl(at: CGPoint(x: 1, y: bar.frame.midY)))
            #expect(!toolbar.containsControl(at: CGPoint(x: primary.frame.maxX - 1, y: bar.frame.midY)))
            let items = bar.subviews.filter { !$0.isHidden && !($0 is CaptureToolbarPlate) }.map(\.frame)
            let content = items.reduce(CGRect.null) { $0.union($1) }
            #expect(content.minX == 12 && bar.bounds.maxX - content.maxX == 12)
            for (index, frame) in items.enumerated() {
                #expect(!frame.isEmpty && bar.bounds.contains(frame))
                #expect(!items.dropFirst(index + 1).contains { frame.intersects($0) })
            }
        }
        let sticker = try #require(widths[.sticker])
        let mosaic = try #require(widths[.mosaic])
        let arrow = try #require(widths[.arrow])
        let rectangle = try #require(widths[.rectangle])
        #expect(sticker == mosaic && mosaic < arrow && arrow < rectangle)
    }

    @Test func smartMaskIsADirectActionIndependentOfManualMosaic() throws {
        let hidden = AnnotationToolbarLayout.hidden, order = AnnotationToolbarLayout.order
        defer { AnnotationToolbarLayout.rebuild(hidden: hidden, order: order) }
        AnnotationToolbarLayout.reset()
        let canvas = NSView(frame: CGRect(x: 0, y: 0, width: 1000, height: 700))
        let toolbar = CaptureToolbarView(offscreen: true)
        canvas.addSubview(toolbar)
        func arrange() {
            toolbar.frame = toolbar.placement(for: canvas.bounds.insetBy(dx: 50, dy: 160), screenBounds: canvas.bounds)
            toolbar.layoutSubtreeIfNeeded()
        }
        func visibleButtons() -> [CaptureToolbarIconButton] {
            toolbar.subviews.compactMap { $0 as? CaptureToolbarIconButton }.filter { !$0.isHidden }
        }
        arrange()
        let withoutScan = toolbar.preferredSize
        #expect(!visibleButtons().contains { $0.label == "智能打码" })
        var presses = 0
        toolbar.onPrivacyScan = { presses += 1 }
        arrange()
        let buttons = visibleButtons().filter { $0.label == "智能打码" }
        try #require(buttons.count == 1)
        let smart = buttons[0]
        let mosaic = try #require(toolbar.toolButtonFramesForTesting().first { $0.tool == .mosaic }?.frame)
        #expect(smart.frame == mosaic.offsetBy(dx: CaptureToolbarView.pitch, dy: 0))
        #expect(toolbar.preferredSize.width == withoutScan.width + CaptureToolbarView.pitch)
        #expect(toolbar.preferredSize.height == withoutScan.height)
        #expect(toolbar.toolButtonFramesForTesting().map(\.tool) == AnnotationToolbarLayout.visibleTools)
        #expect(smart.accessibilityPerformPress() && presses == 1)
        #expect(toolbar.currentTool == .move && toolbar.styleBar == nil)

        AnnotationToolbarLayout.rebuild(hidden: [.mosaic], order: order)
        canvas.frame.size.width = 320
        arrange()
        #expect(!smart.isHidden && canvas.bounds.contains(toolbar.frame))
        #expect(!visibleButtons().contains { $0.label == "马赛克" })
        #expect(canvas.hitTest(canvas.convert(CGPoint(x: smart.frame.midX, y: smart.frame.midY), from: toolbar)) === smart)
        #expect(smart.accessibilityPerformPress() && presses == 2)
        func expectUnavailable() {
            arrange()
            #expect(smart.isHidden && !smart.accessibilityPerformPress())
            #expect(!toolbar.moreMenuItemTitlesForTesting.contains("智能打码…"))
        }
        toolbar.isScrollingCapture = true
        expectUnavailable()
        toolbar.isScrollingCapture = false
        toolbar.isRecordingMode = true
        expectUnavailable()
        toolbar.isRecordingMode = false
        toolbar.onPrivacyScan = nil
        expectUnavailable()
        #expect(presses == 2)
    }

    @Test func narrowSelectionOnlyWrapsOnANarrowScreen() {
        let toolbar = CaptureToolbarView(offscreen: true)
        toolbar.onPrivacyScan = {}
        toolbar.canStartScroll = true
        let screen = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let small = CGRect(x: 350, y: 200, width: 36, height: 32)
        #expect(toolbar.placement(for: small, screenBounds: screen).height == CaptureToolbarView.rowHeight)

        toolbar.setCurrentTool(.rectangle)
        toolbar.setAnnotationStyle(.defaultStyle(for: .rectangle))
        let narrow = CGRect(x: 0, y: 0, width: 320, height: 340)
        for y in [18, 257] {
            let selection = CGRect(x: 20, y: y, width: 260, height: 65)
            let frame = toolbar.placement(for: selection, screenBounds: narrow)
            #expect(narrow.contains(frame) && !frame.intersects(selection))
        }
    }

    @Test func wrappedSlidersUseTheScrollingEditorsAvailableWidth() throws {
        let bar = AnnotationStyleBar(offscreen: true)
        bar.configure(tool: .rectangle, style: .defaultStyle(for: .rectangle))
        bar.frame.size = bar.fittingSize(forWidth: 138)
        bar.layoutSubtreeIfNeeded()
        let groups = bar.subviews.filter { $0.subviews.contains { $0 is NSSlider } }
        try #require(groups.count == 2)
        #expect(groups[0].frame.midY != groups[1].frame.midY)
        for group in groups {
            #expect(group.frame.minX == 7 && group.frame.maxX == bar.bounds.maxX - 7)
        }
    }
}
