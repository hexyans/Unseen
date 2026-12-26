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
        #expect(sticker < mosaic && mosaic < arrow && arrow < rectangle)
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
