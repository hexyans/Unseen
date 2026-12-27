import AppKit
import Testing
@testable import Unseen

struct PrivacyMaskTests {
    @Test func sensitiveLines() {
        for line in ["电话 138 1234 5678", "me@example.org", "IP 192.168.1.10", "Token: abcdef012345",
                     "11010119900101001X", "4111 1111 1111 1111", "微信号：sample_123"] {
            #expect(PrivacyScan.sensitive(line))
        }
        for line in ["明天上午见", "2026-12-25", "token count 120"] {
            #expect(!PrivacyScan.sensitive(line))
        }
    }

    @Test func dateLabelsAndPairedContactDetails() {
        for date in ["昨天", "星期五", "周三", "Yesterday", "Mon", "Friday", "星期二 10:20", "Wednesday 4:10 PM", "：10:35"] {
            #expect(PrivacyScan.chatTimeSuffix(date) == date.startIndex..<date.endIndex)
            let merged = "会话示例… " + date
            #expect(PrivacyScan.chatTimeSuffix(merged) == merged.range(of: date))
        }
        for text in ["昨天见过", "周末", "MondayMorning", "common", "12:92"] {
            #expect(PrivacyScan.chatTimeSuffix(text) == nil)
        }
        #expect(PrivacyScan.sensitive("两个电话 13812345678 13912345678"))
        #expect(PrivacyScan.sensitive("私信 @sample_demo"))
        #expect(!PrivacyScan.sensitive("订单号：9876543210123456"))
    }

    @Test func syntheticChat() throws {
        let c = try #require(CGContext(data: nil, width: 500, height: 400, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(gray: 0.95, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 500, height: 400))
        c.setFillColor(red: 0.1, green: 0.3, blue: 0.7, alpha: 1)
        for (x, y) in [(16, 70), (444, 180), (16, 250), (230, 340)] {
            c.fill(CGRect(x: x, y: 400 - y - 40, width: 40, height: 40))
        }
        let image = try #require(c.makeImage())
        let name = CGRect(x: 68, y: 71, width: 56, height: 13)
        let message = CGRect(x: 78, y: 103, width: 140, height: 16)
        let reply = CGRect(x: 372, y: 192, width: 50, height: 16)
        let title = CGRect(x: 210, y: 18, width: 80, height: 16)
        let masks = PrivacyScan.chatRegions(image, lines: [name, message, reply, title])
        for p in [CGPoint(x: 36, y: 90), CGPoint(x: 464, y: 200), CGPoint(x: 36, y: 270),
                  CGPoint(x: 90, y: 75), CGPoint(x: 240, y: 26)] {
            #expect(masks.contains { $0.contains(p) })
        }
        for p in [CGPoint(x: 100, y: 110), CGPoint(x: 393, y: 200), CGPoint(x: 250, y: 360)] {
            #expect(!masks.contains { $0.contains(p) })
        }
    }
}

extension PrivacyMaskTests {
    @MainActor @Test func nearFullHeightSelectionKeepsSmartMaskClickable() throws {
        let screen = CGRect(x: 0, y: 0, width: 768, height: 600)
        let crop = CGRect(x: 130, y: 4, width: 300, height: 563)
        let overlay = CaptureOverlayView(frame: screen, mode: .region, prefilledSelection: crop,
                                         showCrosshair: false, rendersOffscreen: true)
        overlay.onStartScroll = { _ in }
        overlay.revealToolbarForTesting()
        overlay.layoutSubtreeIfNeeded()
        let toolbar = try #require(overlay.subviews.compactMap { $0 as? CaptureToolbarView }.first)
        let button = try #require(toolbar.subviews.compactMap { $0 as? CaptureToolbarIconButton }
            .first { $0.accessibilityIdentifier() == "capture-toolbar-privacy" })
        #expect(overlay.isIndicatorVisibleForTesting && !button.isHiddenOrHasHiddenAncestor)
        #expect(!toolbar.frame.intersects(overlay.indicatorFrameForTesting))
        let center = overlay.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), from: button)
        #expect(overlay.hitTest(center) === button)
    }

    @MainActor @Test func undoingPrivacyMaskRestoresTheFullToolbarAfterANudge() throws {
        // At 640 pt the extra scroll action also changes the number of rows.
        for width: CGFloat in [640, 768] {
            let screen = CGRect(x: 0, y: 0, width: width, height: 600)
            let crop = screen.insetBy(dx: 150, dy: 140)
            let overlay = CaptureOverlayView(frame: screen, mode: .region, prefilledSelection: crop,
                                             showCrosshair: false, rendersOffscreen: true)
            overlay.onStartScroll = { _ in }
            overlay.revealToolbarForTesting()
            overlay.layoutSubtreeIfNeeded()
            let original = overlay.toolbarFrameForTesting
            overlay.addAnnotationForTesting(.privacyMask([CGRect(x: 0.2, y: 0.2, width: 0.2, height: 0.2)]))
            overlay.layoutSubtreeIfNeeded()
            let masked = overlay.toolbarFrameForTesting
            #expect(masked.height == CaptureToolbarView.rowHeight && masked.size != original.size)
            #expect(!overlay.toolbarButtonFramesForTesting().contains { $0.action == .scroll })
            overlay.nudgeSelectionForTesting(dx: 1, dy: 0)
            #expect(overlay.undoForTesting())
            overlay.layoutSubtreeIfNeeded()
            #expect(overlay.toolbarFrameForTesting == original.offsetBy(dx: 1, dy: 0))
            let scroll = try #require(overlay.toolbarButtonFramesForTesting().first { $0.action == .scroll })
            #expect(overlay.toolbarFrameForTesting.contains(scroll.frame))
            #expect(overlay.redoForTesting())
            overlay.layoutSubtreeIfNeeded()
            #expect(overlay.toolbarFrameForTesting == masked.offsetBy(dx: 1, dy: 0))
        }
    }

    @MainActor @Test func reviewAndExport() throws {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let overlay = CaptureOverlayView(frame: frame, mode: .region, prefilledSelection: frame.insetBy(dx: 50, dy: 50),
                                         showCrosshair: false, rendersOffscreen: true)
        overlay.revealToolbarForTesting()
        let toolbar = try #require(overlay.subviews.compactMap { $0 as? CaptureToolbarView }.first)
        #expect(toolbar.currentTool == .move && toolbar.styleBar == nil)
        let button = try #require(toolbar.subviews.compactMap { $0 as? CaptureToolbarIconButton }
            .first { $0.accessibilityIdentifier() == "capture-toolbar-privacy" })
        #expect(!button.isHiddenOrHasHiddenAncestor)
        #expect(button.accessibilityPerformPress())
        let review = try #require(overlay.subviews.compactMap { $0 as? PrivacyReviewView }.first)
        review.apply()
        #expect(overlay.annotationsForTesting.isEmpty)
        let box = CGRect(x: 0.25, y: 0.125, width: 0.5, height: 0.25)
        let other = CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.1)
        review.show([box, other])
        review.toggle(at: CGPoint(x: 0.2, y: 0.85))
        review.apply()
        #expect(overlay.annotationsForTesting == [.privacyMask([box])])
        #expect(overlay.undoForTesting())
        #expect(overlay.annotationsForTesting.isEmpty)
        #expect(overlay.redoForTesting())
        let c = try #require(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in 0..<128 {
            c.setFillColor(gray: x.isMultiple(of: 2) ? 0 : 1, alpha: 1)
            c.fill(CGRect(x: x, y: 0, width: 1, height: 128))
        }
        let base = try #require(c.makeImage())
        let size = CGSize(width: 64, height: 64)
        let batch = Annotation.privacyMask([box, other], blockSize: 7)
        let manual = [box, other].map {
            Annotation(tool: .mosaic, points: [$0.origin, CGPoint(x: $0.maxX, y: $0.maxY)],
                       color: .black, lineWidth: 0, mosaicBlockSize: 7)
        }
        func pixels(_ items: [Annotation]) throws -> Data {
            let image = try #require(AnnotationRenderer.flattened(base: base, annotations: items, referencePointSize: size))
            return try #require(image.dataProvider?.data) as Data
        }
        let actual = try pixels([batch])
        let expected = try pixels(manual)
        let original = try pixels([])
        #expect(actual == expected)
        #expect(actual != original)
        #expect(overlay.performMoreMenuForTesting(title: "智能打码…"))
        overlay.cancelOperation(nil)
        #expect(overlay.annotationsForTesting == [.privacyMask([box])])
    }
}

extension PrivacyMaskTests {
    @Test(arguments: [true, false]) func chatWithoutNicknameOCR(dark: Bool) throws {
        let c = try #require(CGContext(data: nil, width: 960, height: 600, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: 600)
        c.scaleBy(x: 1, y: -1)
        func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ gray: CGFloat, radius: CGFloat = 0) {
            c.setFillColor(gray: gray, alpha: 1)
            c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                             cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.fillPath()
        }
        let bg: CGFloat = dark ? 0.09 : 0.93
        fill(0, 0, 960, 600, 0.5)
        fill(490, 0, 470, 600, bg)
        fill(490, 54, 470, 1, 0.7)
        for y in [100, 220, 450] {
            fill(508, y, 44, 44, 1-bg, radius: 6)
            fill(514, y+6, 32, 32, bg, radius: 4)
            for i in 0..<6 { fill(564+i*14, y+2, 10, 13, 0.58) }
            if y == 220 {
                fill(564, y+24, 132, 132, 0.32, radius: 12)
            } else {
                fill(564, y+24, 165, 44, dark ? 0.18 : 1, radius: 6)
            }
        }
        fill(900, 392, 44, 44, 0.6, radius: 5)
        fill(726, 392, 160, 44, 0.72, radius: 6)
        let title = CGRect(x: 510, y: 16, width: 112, height: 21)
        let message = CGRect(x: 575, y: 136, width: 112, height: 19)
        let image = try #require(c.makeImage())
        let regions = PrivacyScan.chatRegions(image, lines: [title, message])
        for (x,y) in [(530,120),(530,240),(530,470),(920,410),(612,108),(612,230),(612,460),(560,26)] {
            #expect(regions.contains { $0.contains(CGPoint(x: x,y: y)) }, "missed \(x),\(y)")
        }
        for (x,y) in [(635,290),(612,146),(766,410),(612,490)] {
            #expect(!regions.contains { $0.contains(CGPoint(x: x,y: y)) }, "unexpected \(x),\(y)")
        }
    }
}

extension PrivacyMaskTests {
    @Test func glyphsAndStickersAreNotAvatars() {
        let text = CGRect(x: 8, y: 12, width: 300, height: 32)
        let glyph = CGRect(x: 10, y: 14, width: 27, height: 28)
        let sticker = CGRect(x: 120, y: 80, width: 140, height: 140)
        let layout = ChatLayout(width: 720, components: [glyph, sticker,
            CGRect(x: 44, y: 14, width: 56, height: 27),
            CGRect(x: 154, y: 100, width: 40, height: 40)], lines: [text])
        #expect(layout.regions().isEmpty)
    }
}

extension PrivacyMaskTests {
    @Test @MainActor func compactMosaicBarAndCorrection() throws {
        let frame = CGRect(x: 0, y: 0, width: 920, height: 520)
        let crop = CGRect(x: 180, y: 210, width: 540, height: 240)
        let overlay = CaptureOverlayView(frame: frame, mode: .region, prefilledSelection: crop,
                                         showCrosshair: false, rendersOffscreen: true)
        overlay.revealToolbarForTesting()
        overlay.selectToolForTesting(.mosaic)
        overlay.layoutSubtreeIfNeeded()
        func child<T: NSView>(_ type: T.Type, of parent: NSView) throws -> T {
            try #require(parent.subviews.compactMap { $0 as? T }.first)
        }
        let toolbar = try child(CaptureToolbarView.self, of: overlay)
        let bar = try child(AnnotationStyleBar.self, of: toolbar)
        let plate = try child(CaptureToolbarPlate.self, of: toolbar)
        #expect(bar.frame.width < plate.frame.width)
        #expect(abs(bar.frame.midX - plate.frame.midX) < 0.5)
        #expect(bar.frame.height == plate.frame.height)
        #expect(bar.frame.height == CaptureToolbarView.rowHeight)
        for x in [2, plate.frame.maxX - 2] {
            #expect(!toolbar.containsControl(at: CGPoint(x: x, y: bar.frame.midY)))
        }
        let sliders = bar.subviews.filter { !$0.isHidden }.flatMap { $0.subviews.compactMap { $0 as? NSSlider } }
        #expect(sliders.count == 2)
        for slider in sliders {
            let group = try #require(slider.superview)
            let labels = group.subviews.compactMap { $0 as? NSTextField }
            #expect(labels.count == 2)
            #expect(labels.allSatisfy { $0.frame.width >= ceil($0.intrinsicContentSize.width) })
            let frames = labels.map(\.frame) + [slider.frame]
            for (index, rect) in frames.enumerated() {
                #expect(group.bounds.contains(rect) && !rect.isEmpty)
                #expect(!frames.dropFirst(index + 1).contains { rect.intersects($0) })
            }
        }
        #expect(overlay.toolbarMoreMenuTitlesForTesting.filter { $0.contains("打码") } == ["智能打码…"])
        for name in [NSAppearance.Name.darkAqua, .aqua] {
            toolbar.appearance = NSAppearance(named: name)
            let rep = try #require(toolbar.bitmapImageRepForCachingDisplay(in: toolbar.bounds))
            toolbar.cacheDisplay(in: toolbar.bounds, to: rep)
            #expect(rep.cgImage != nil)
        }
        #expect(!bar.subviews.contains { $0 is CaptureToolbarIconButton })
        let button = try #require(toolbar.subviews.compactMap { $0 as? CaptureToolbarIconButton }
            .first { $0.accessibilityIdentifier() == "capture-toolbar-privacy" })
        #expect(button.accessibilityPerformPress())
        let review = try child(PrivacyReviewView.self, of: overlay)
        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let start = CGPoint(x: crop.midX, y: crop.midY)
        let end = CGPoint(x: start.x + 54, y: start.y - 24)
        // The offscreen editor has no snapshot. Do not allow a blind drag
        // to create a mask that could later be applied to a different frame.
        review.mouseDown(with: try event(.leftMouseDown, start))
        review.mouseDragged(with: try event(.leftMouseDragged, end))
        review.mouseUp(with: try event(.leftMouseUp, end))
        review.apply()
        #expect(overlay.annotationsForExport.isEmpty && review.superview === overlay)
        #expect(try child(NSTextField.self, of: review).stringValue.contains("重新截图"))
        // OCR failure on a frozen frame still permits manual corrections.
        review.show(nil)
        review.mouseDown(with: try event(.leftMouseDown, start))
        review.mouseDragged(with: try event(.leftMouseDragged, end))
        review.mouseUp(with: try event(.leftMouseUp, end))
        let canvas = try child(AnnotationCanvasView.self, of: overlay)
        #expect(canvas.draft?.isPrivacyMask == true)
        #expect(overlay.annotationsForExport.isEmpty)
        let label = try child(NSTextField.self, of: review)
        #expect(label.frame.width >= label.intrinsicContentSize.width)
        review.apply()
        #expect(overlay.annotationsForExport.count == 1)
        let box = try #require(overlay.annotationsForExport.last?.boundingRectNormalized)
        #expect(abs(box.minX - 0.5) < 0.001 && abs(box.minY - 0.5) < 0.001)
        #expect(abs(box.width - 0.1) < 0.001 && abs(box.height - 0.1) < 0.001)
        #expect(overlay.undoForTesting())
    }
}
