import CoreGraphics
import Testing
@testable import UnfoldKit

/// The folds of the strip, worked out by hand for a page 370 points wide: the open cover is 148, a heard
/// one 29.6 and a coming one 45.88 before they stretch to fill it.
struct FoldedStripTests {
    private func strip(_ count: Int, open: Int, width: CGFloat = 370) -> FoldedStrip { FoldedStrip(count: count, open: open, width: width) }

    @Test func asInTheDrawing() {
        let strip = strip(6, open: 2)
        #expect(strip.side == 148 && strip.height == 157 && strip.width == 370)
        #expect(strip.panels.map(\.index) == Array(0..<6))
        // 222 points beside the open one, for 196.84 of folded covers.
        #expect(strip.panels.map(\.width) == [33, 34, 148, 52, 51, 52])
        #expect(strip.panels.map(\.left) == [0, 9, 0, 9, 0, 9])
        #expect(strip.panels.map(\.right) == [9, 0, 0, 0, 9, 0])
    }

    @Test func oneBookLiesOpenAndTwoDoNotStretchWithoutEnd() {
        #expect(strip(1, open: 0).panels == [.init(index: 0, width: 148, left: 0, right: 0)])
        #expect(strip(2, open: 0).panels.map(\.width) == [148, 64])
        #expect(strip(2, open: 1).panels.map(\.width) == [41, 148])
    }

    @Test func ofManyTheNearestAreShown() {
        func shown(_ open: Int) -> [Int] { strip(40, open: open).panels.map(\.index) }
        #expect(shown(0) == Array(0...6))
        #expect(shown(20) == Array(16...24))
        #expect(shown(39) == Array(29...39))
        for open in 0..<40 {
            let strip = strip(40, open: open)
            #expect(strip.width == 370 && strip.panels.map(\.width).min()! >= 20, "\(open)")
        }
    }

    @Test func onAWidePageTheCoverStopsGrowing() {
        let strip = strip(6, open: 2, width: 668)
        #expect(strip.side == 220 && strip.height == 233 && strip.width == 630)
        #expect(FoldedStrip.openSide(in: 668) == 220 && FoldedStrip.openHeight(in: 668) == 233 && FoldedStrip.openHeight(in: 370) == 157)
    }

    @Test func withoutRoomOrABookThereIsNothing() {
        #expect(strip(6, open: 2, width: 0).panels.isEmpty && strip(0, open: 0).panels.isEmpty && strip(3, open: 3).panels.isEmpty)
        #expect(FoldedStrip(count: 0, side: 84).panels.isEmpty && FoldedStrip(count: 0, side: 84).width == 0)
    }

    @Test func withoutAnOpenOneTheFoldsAreEvenAndMeet() {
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
