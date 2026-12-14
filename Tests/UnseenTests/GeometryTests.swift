import Foundation
import Testing
@testable import Unseen

struct GeometryTests {
    @Test func placementTilesOddDisplays() {
        for width in [899, 1200, 1921] {
            let area = CGRect(x: -width, y: -201, width: width, height: 799)
            for cycle in 0...2 {
                let left = WindowPlacementZone.left.frame(in: area, cycle: cycle)
                let right = WindowPlacementZone.right.frame(in: area, cycle: (3 - cycle) % 3)
                #expect(left.maxX == right.minX)
                #expect(left.union(right) == area)
            }
            for zone in WindowPlacementZone.allCases {
                #expect(area.contains(zone.frame(in: area)))
            }
            #expect(WindowPlacementLayout.zone(at: CGPoint(x: area.midX, y: area.midY), in: area) == .maximize)
        }
    }

    @Test func snappingHasHysteresisAndKeepsSmallSelections() {
        var snap = SelectionSnapping(targets: [CGRect(x: 100, y: 100, width: 100, height: 100)])
        func x(_ value: CGFloat, anchor: CGFloat = 0) -> CGFloat {
            snap.snap(CGPoint(x: value, y: 0), from: CGPoint(x: anchor, y: 0)).x
        }
        #expect(x(94) == 100)
        #expect(x(109) == 100)
        #expect(x(111) == 111)
        #expect(x(108) == 108)
        #expect(x(99, anchor: 97) == 99)
    }

    @Test func aspectRatiosStayInsideBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 240)
        for ratio in AspectLock.ratios.values {
            let rect = AspectLock.fit(CGRect(x: 180, y: 50, width: 300, height: 60),
                                      ratio: ratio, within: bounds, pixelSide: 2)
            #expect(bounds.contains(rect))
            #expect(abs(rect.width / rect.height - ratio) < 0.0001)
        }
        #expect(AspectLock.ratio(for: 0) == nil)
    }
}
