import CoreGraphics
import Foundation
import Testing
@testable import Unseen

struct WindowListTests {
    private func row(_ number: Int, _ quartz: CGRect, pid: Int = 42) -> [String: Any] {
        [
            kCGWindowNumber as String: number, kCGWindowBounds as String: quartz.dictionaryRepresentation,
            kCGWindowLayer as String: 2, kCGWindowOwnerPID as String: pid,
            kCGWindowOwnerName as String: "Owner", kCGWindowName as String: "Window \(number)"
        ]
    }

    @Test(arguments: [
        CGRect(x: -1280, y: 100, width: 1280, height: 720),
        CGRect(x: 20, y: 900, width: 1024, height: 768),
        CGRect(x: 0, y: -1080, width: 1920, height: 1080),
        CGRect(x: 1600, y: -120, width: 1200, height: 800)
    ])
    func coordinatesMatchAcrossCaptureAndPlacement(_ screen: CGRect) throws {
        let local = CGRect(x: 12.5, y: 45.5, width: 140, height: 250)
        let global = local.offsetBy(dx: screen.minX, dy: screen.minY)
        let quartz = CGRect(x: global.minX, y: 900 - global.maxY, width: global.width, height: global.height)
        let raw = [row(9, quartz)]
        let instant = try #require(WindowList.candidates(from: raw, primaryMaxY: 900, ownPID: 99).first)
        let hover = try #require(WindowList.candidates(from: raw, primaryMaxY: 900, ownPID: 99, overlayScreen: screen).first)
        #expect(instant.bounds == global)
        #expect(hover.bounds == local)
        #expect(DisplayCoordinates.flip(instant.bounds, primaryMaxY: 900) == quartz)
        #expect(ScrollCaptureController.pointerPoint(region: instant.bounds, primaryScreenMaxY: 900)
                == CGPoint(x: quartz.midX, y: quartz.midY))
        let wheel = ScrollCaptureController.wheelPoint(region: global, primaryScreenMaxY: 900)
        #expect(quartz.contains(wheel))
        #expect(wheel.y > quartz.midY)
    }

    @Test func overlayPreservesZOrderAndRequiresOwnershipWithoutClippingCrossDisplayWindows() {
        let screen = CGRect(x: -800, y: 0, width: 800, height: 900)
        let crossing = CGRect(x: -32, y: 100, width: 64, height: 150)
        var incomplete = row(2, crossing)
        incomplete[kCGWindowOwnerPID as String] = nil
        let raw = [
            row(7, crossing), incomplete, [:],
            row(1, CGRect(x: 20, y: 0, width: 80, height: 300)), row(5, crossing, pid: 99)
        ]
        let instant = WindowList.candidates(from: raw, primaryMaxY: 900, ownPID: 42)
        #expect(instant.map(\.windowNumber) == [7, 2, 1, 5])
        let hover = WindowList.candidates(from: raw, primaryMaxY: 900, ownPID: 42, overlayScreen: screen)
        #expect(hover.map(\.windowNumber) == [7, 5])
        #expect(hover.map(\.isOwnedBySelf) == [true, false])
        #expect(hover.first?.windowName == "Window 7")
        #expect(hover.first?.bounds == CGRect(x: 768, y: 650, width: 64, height: 150))
    }

    @Test func malformedDimensionsDoNotProduceAnInvalidSelection() {
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 700)
        let rect = CGRect(x: 10, y: 10, width: 300, height: 150)
        let point = CGPoint(x: 150, y: 120)
        for ratio in [CGFloat.nan, .infinity, 0, -1] {
            #expect(AspectLock.fit(rect, ratio: ratio, within: bounds) == rect)
            #expect(AspectLock.adjust(anchor: .zero, point: point, ratio: ratio) == point)
        }
        let invalid = CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 900)
        #expect(WindowPlacementLayout.zone(at: point, in: invalid) == nil)
    }
}
