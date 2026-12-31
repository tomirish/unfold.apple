import CoreGraphics
import Testing
@testable import UnfoldKit

/// The strip of a series, worked out by hand: 370 points is an iPhone's column, 668 the open Duo's.
struct SlidingStripTests {
    private func strip(_ count: Int, width: CGFloat = 370) -> SlidingStrip { SlidingStrip(count: count, width: width) }

    @Test func ofManyBooksAFoldIsHalfACover() {
        let phone = strip(22), duo = strip(22, width: 668)
        #expect(phone.side == 148 && phone.hang == 16 && phone.height == 164 && phone.fold == 74)
        #expect(phone.length == 21 * 74 + 148 && phone.travel == 1332)
        #expect(duo.side == 220 && duo.hang == 24 && duo.fold == 110 && duo.travel == 21 * 110 + 220 - 668)
    }

    @Test func aSeriesThatFitsDoesNotSlide() {
        #expect(strip(3).fold == 111 && strip(4).fold == 74 && strip(5, width: 668).fold == 112)
        for strip in [strip(1), strip(2), strip(3), strip(4), strip(5, width: 668), strip(0)] {
            #expect(strip.travel == 0 && strip.offset(at: 1) == 0 && strip.length <= strip.width)
        }
        // Two don't stretch without end.
        #expect(strip(2).fold == 118 && strip(2).length == 266)
    }

    @Test func eachBookHasSomeWayToSlide() {
        for width in [288, 370, 668] as [CGFloat] {
            for count in 2...200 {
                let strip = strip(count, width: width)
                guard strip.travel > 0 else { continue }
                #expect(strip.travel / CGFloat(count - 1) >= strip.side * 0.19, "\(count) in \(width)")
                #expect(strip.fold < strip.side * 0.8)
            }
        }
        #expect(strip(5).fold == 86 && strip(5).travel == 122)
    }

    @Test func theFirstLiesAtTheLeftAndTheLastAtTheRight() {
        let strip = strip(22)
        func opens(_ book: Int) -> CGFloat { strip.left(of: book, at: CGFloat(book)) - strip.offset(at: CGFloat(book)) }
        #expect(opens(0) == 0 && abs(opens(21) - 222) < 1e-9)
        #expect((1..<22).allSatisfy { opens($0) > opens($0 - 1) })
    }

    @Test func howFarItSlidAndTheOpenPlaceAreTheSameThing() {
        let strip = strip(60)
        for place in stride(from: 0, through: 59, by: 0.25) as StrideThrough<CGFloat> {
            #expect(abs(strip.place(slid: strip.offset(at: place)) - place) < 1e-9)
        }
        #expect(strip.place(slid: -80) == 0 && strip.place(slid: strip.travel + 80) == 59)
        #expect(strip.offset(at: -1) == 0 && strip.offset(at: 90) == strip.travel)
        #expect(strip.book(slid: strip.offset(at: 7.4)) == 7 && strip.book(slid: strip.offset(at: 7.6)) == 8)
    }

    /// One folds as the next unfolds: the covers meet at every moment, and the whole is as long as before.
    @Test func thePanelsAlwaysMeet() {
        for strip in [strip(3), strip(22), strip(22, width: 668)] {
            for place in stride(from: 0, through: CGFloat(strip.count - 1), by: 0.125) {
                let panels = (0..<strip.count).map { strip.panel($0, at: place) }
                #expect(zip(panels, panels.dropFirst()).allSatisfy { abs($0.right - $1.left) < 1e-9 }, "\(place)")
                for (index, panel) in panels.enumerated() {
                    let next = index + 1 < strip.count ? strip.left(of: index + 1, at: place) : strip.length
                    #expect(abs(strip.left(of: index, at: place) + panel.width - next) < 1e-9, "\(index) at \(place)")
                }
            }
        }
    }

    @Test func theOpenCoverIsFlatAndHalfWayDown() {
        let panel = strip(22).panel(13, at: 13)
        #expect(panel == .init(index: 13, width: 148, left: 8, right: 8))
        let between = strip(22).panel(13, at: 12.5)
        #expect(between.width == 111)
    }

    /// Counted from the open cover, every fold would flip with each book that goes by.
    @Test func aFoldKeepsItsDirectionWhileTheStripSlides() {
        let strip = strip(22)
        for index in 0..<22 {
            for place in stride(from: 0, through: 21, by: 0.125) as StrideThrough<CGFloat> {
                let panel = strip.panel(index, at: place), falls = panel.right - panel.left
                #expect(index.isMultiple(of: 2) ? falls >= 0 : falls <= 0, "\(index) at \(place)")
                if abs(CGFloat(index) - place) >= 2 { #expect(abs(falls) == 16) }
            }
        }
    }

    @Test func aPointOfTheStripIsACover() {
        let strip = strip(22)
        #expect(strip.book(under: 0, at: 21) == 0 && strip.book(under: 74 * 3 + 1, at: 21) == 3)
        // The open one is twice as wide, and those after it are further right.
        #expect(strip.book(under: 74 * 5 + 147, at: 5) == 5 && strip.book(under: 74 * 5 + 149, at: 5) == 6)
        #expect(strip.book(under: strip.length - 1, at: 0) == 21)
        #expect(strip.book(under: -1, at: 0) == nil && strip.book(under: strip.length + 1, at: 0) == nil)
    }

    @Test func withoutRoomOrABookNothingBreaks() {
        #expect(strip(0).length == 0 && strip(0).place(slid: 5) == 0 && strip(0).book(under: 0, at: 0) == nil)
        #expect(strip(22, width: 0).side == 0 && strip(22, width: 0).travel == 0)
        #expect(strip(1).panel(0, at: 0) == .init(index: 0, width: 148, left: 8, right: 8))
    }

    @Test func aFingerOnTheProgressLinePointsAtABook() {
        let pieces = [10, 20, 10].map { UnfoldKit.Shelf.Piece(length: $0, heard: 0) }
        let spans = UnfoldKit.Shelf.spans(of: pieces, width: 400)
        func at(_ x: CGFloat) -> CGFloat { UnfoldKit.Shelf.place(at: x, on: spans) }
        #expect(at(-20) == 0 && at(0) == 0 && at(500) == 2)
        for (index, span) in spans.enumerated() { #expect(abs(at(span.x + span.width / 2) - CGFloat(index)) < 1e-9) }
        // Evenly from one to the next.
        #expect(abs(at(spans[1].x) - 0.5) < 1e-9 && abs(at(spans[2].x - 0.01) - 1.5) < 0.01)
        #expect(UnfoldKit.Shelf.place(at: 10, on: []) == 0)
    }

    @Test func aCoverIsLaidFromEdgeToEdge() {
        let panel = SlidingStrip.Panel(index: 0, width: 59, left: 9, right: 0), lay = panel.transform(side: 84)
        func lands(_ x: CGFloat, _ y: CGFloat, _ at: CGPoint) -> Bool {
            let point = CGPoint(x: x, y: y).applying(lay)
            return abs(point.x - at.x) < 1e-9 && abs(point.y - at.y) < 1e-9
        }
        #expect(lands(0, 0, CGPoint(x: 0, y: 9)) && lands(84, 0, CGPoint(x: 59, y: 0)))
        #expect(lands(0, 84, CGPoint(x: 0, y: 93)) && lands(84, 84, CGPoint(x: 59, y: 84)))
    }
}
