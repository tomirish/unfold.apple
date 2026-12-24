import CoreGraphics
import Testing
@testable import UnfoldKit

/// The even folds of the strip on Stats.
struct FoldedStripTests {
    @Test func theFoldsAreEvenAndMeet() {
        #expect(FoldedStrip(count: 0, side: 84).panels.isEmpty && FoldedStrip(count: 0, side: 84).width == 0)
        let strip = FoldedStrip(count: 90, side: 84)
        #expect(strip.height == 93 && strip.width == 90 * 59)
        #expect(Set(strip.panels.map(\.width)) == [59])
        #expect(strip.panels.prefix(3).map(\.left) == [0, 9, 0] && strip.panels.prefix(3).map(\.right) == [9, 0, 9])
        #expect(zip(strip.panels, strip.panels.dropFirst()).allSatisfy { $0.right == $1.left })
    }

    @Test func aCoverIsLaidFromEdgeToEdge() {
        let panel = FoldedStrip.Panel(index: 0, width: 59, left: 9, right: 0), lay = panel.transform(side: 84)
        func lands(_ x: CGFloat, _ y: CGFloat, _ at: CGPoint) -> Bool {
            let point = CGPoint(x: x, y: y).applying(lay)
            return abs(point.x - at.x) < 1e-9 && abs(point.y - at.y) < 1e-9
        }
        #expect(lands(0, 0, CGPoint(x: 0, y: 9)) && lands(84, 0, CGPoint(x: 59, y: 0)))
        #expect(lands(0, 84, CGPoint(x: 0, y: 93)) && lands(84, 84, CGPoint(x: 59, y: 84)))
    }
}
