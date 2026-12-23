import Testing
@testable import UnfoldKit

/// The stretch of the slider, over chapters as servers really send them.
struct ChapterSpanTests {
    private func chapters(_ bounds: [(Double, Double)]) -> [Chapter] {
        bounds.enumerated().map { Chapter(id: $0.offset, start: $0.element.0, end: $0.element.1, title: "\($0.offset + 1)") }
    }

    @Test func firstMiddleAndLast() {
        let list = chapters([(0, 50), (50, 110), (110, 180)])
        #expect(list.span(at: 0, in: 180) == 0...50)
        #expect(list.span(at: 50, in: 180) == 50...110)
        #expect(list.span(at: 180, in: 180) == 110...180)
    }

    /// The place would stand still at the end of the slider while the sound goes on.
    @Test func aGapBelongsToTheChapterBeforeIt() {
        let list = chapters([(5, 40), (50, 100), (110, 150)])
        #expect(list.span(at: 2, in: 180) == 0...50)
        #expect(list.span(at: 45, in: 180) == 0...50)
        #expect(list.span(at: 105, in: 180) == 50...110)
        #expect(list.span(at: 170, in: 180) == 110...180)
    }

    @Test func anOverlapEndsWhereTheNextChapterStarts() {
        let list = chapters([(0, 60), (50, 130), (110, 250)])
        #expect(list.span(at: 49, in: 180) == 0...50)
        #expect(list.span(at: 55, in: 180) == 50...110)
        #expect(list.span(at: 120, in: 180) == 110...180)
    }

    /// Two marks at one time: the later one plays, and has a length.
    @Test func aChapterWithNoLengthIsPassedOver() {
        #expect(chapters([(0, 50), (50, 50), (50, 180)]).span(at: 50, in: 180) == 50...180)
        #expect(chapters([(0, 180), (180, 180)]).span(at: 180, in: 180) == nil)
    }

    @Test func noChaptersOrOneSaysNoMoreThanTheBook() {
        #expect(chapters([]).span(at: 10, in: 180) == nil)
        #expect(chapters([(0, 180)]).span(at: 10, in: 180) == nil)
    }

    @Test func thePlaceIsAlwaysInItsSpan() throws {
        for list in [chapters([(5, 40), (50, 100), (110, 150)]), chapters([(0, 60), (50, 130), (110, 250)])] {
            for time in stride(from: 0.0, through: 180, by: 2.5) {
                #expect(try #require(list.span(at: time, in: 180)).contains(time))
            }
        }
    }
}
