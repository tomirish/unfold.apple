import Foundation
import Testing
@testable import UnfoldKit

struct YearBookTests {
    /// The narrowest iPhone, an iPhone, a folded Duo, an open one with its crease beside the middle, an iPad.
    static let books = [YearBook(width: 288, crease: 144, name: 18), YearBook(width: 370, crease: 185, name: 20),
                        YearBook(width: 434, crease: 217, name: 20), YearBook(width: 850, crease: 459, name: 20),
                        YearBook(width: 968, crease: 484, name: 24)]

    @Test(arguments: books) func sixMonthsLieOnEachPageAndNoneTouchesAnother(book: YearBook) {
        let places = (1...12).map(book.place)
        let left = CGRect(x: 0, y: 0, width: book.crease, height: book.height)
        let right = CGRect(x: book.crease, y: 0, width: book.width - book.crease, height: book.height)
        #expect(places[..<6].allSatisfy(left.contains) && places[6...].allSatisfy(right.contains))
        for one in places.indices { for other in places.indices where other > one { #expect(!places[one].intersects(places[other])) } }
    }

    @Test(arguments: books) func aFingerCanHitEveryMonth(book: YearBook) {
        #expect((1...12).allSatisfy { book.place(ofMonth: $0).width >= 44 && book.place(ofMonth: $0).height >= 44 })
    }

    @Test(arguments: books) func everyDayOfEveryMonthLiesInItsMonthsPlace(book: YearBook) {
        for month in 1...12 {
            let place = book.place(ofMonth: month), room = CGRect(origin: .zero, size: place.size)
            for blanks in 0...6 {
                let squares = (1...31).map { book.square(ofDay: $0, blanks: blanks) }
                #expect(squares.allSatisfy(room.contains), "month \(month), \(blanks) blanks")
                #expect(Set(squares.map { "\(Int($0.midX)) \(Int($0.midY))" }).count == 31)
            }
        }
    }

    /// December 2026 starts on a Tuesday.
    @Test func daysLineUpByTheirWeekday() {
        let book = YearBook(width: 370, crease: 185, name: 20), december = CalendarMonth(year: 2026, month: 12)
        let sunday = december.blanks(firstWeekday: 1), monday = december.blanks(firstWeekday: 2)
        #expect(sunday == 2 && monday == 1)
        func at(_ day: Int, _ blanks: Int) -> CGPoint { book.square(ofDay: day, blanks: blanks).origin }
        #expect(at(1, sunday) == CGPoint(x: 2 * book.pitch, y: 20) && at(1, monday) == CGPoint(x: book.pitch, y: 20))
        #expect(at(6, sunday) == CGPoint(x: 0, y: 20 + book.pitch) && at(6, monday) == CGPoint(x: 6 * book.pitch, y: 20))
    }

    @Test func monthsReadAcrossThenDownThreeBesideEachOtherWhenWide() {
        let narrow = YearBook(width: 370, crease: 185, name: 20), wide = YearBook(width: 850, crease: 425, name: 20)
        #expect(narrow.columns == 2 && wide.columns == 3)
        for book in [narrow, wide] {
            for first in [1, 7] {
                let places = (first..<(first + 6)).map(book.place)
                #expect(places[1].minY == places[0].minY && places[1].minX > places[0].maxX)
                #expect(places[book.columns].minX == places[0].minX && places[book.columns].minY > places[0].maxY)
            }
        }
        #expect(wide.height < narrow.height * 1.2)
    }

    /// An open Duo is 950 wide, with the tabs at its right side.
    @Test func thePagesMeetOnTheFold() {
        #expect(YearBook.crease(left: 16, width: 850, screen: 950) == 459)
        #expect(YearBook.crease(left: 16, width: 370, screen: 402) == 185)
        // The player beside the pages, and a window far from the middle.
        #expect(YearBook.crease(left: 491, width: 380, screen: 950) == 190)
        #expect(YearBook.crease(left: 0, width: 600, screen: 1400) == 300)
    }
}

@MainActor
struct BookOpeningTests {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1000)
        var waits: [TimeInterval] = []
    }

    private func opening(_ clock: Clock) -> BookOpening {
        BookOpening(now: { clock.now }, wait: { clock.waits.append($0); clock.now += $0 })
    }

    @Test func closedAtFirstFlatAtTheEndAndNeverBackwards() {
        let shares = stride(from: -0.1, through: BookOpening.length + 0.1, by: 1.0 / 120).map(BookOpening.share(after:))
        #expect(shares.first == 0 && shares.last == 1 && shares == shares.sorted())
        #expect(zip(shares, shares.dropFirst()).allSatisfy { $1 - $0 < 0.02 })
        #expect(BookOpening.share(after: BookOpening.length) == 1 && BookOpening.length < 1.6)
    }

    @Test func opensOncePerVisit() async {
        let clock = Clock(), opening = opening(clock)
        #expect(!opening.isOpen && opening.share(at: clock.now + 50) == 0)
        await opening.run(moves: true)
        #expect(opening.isOpen && opening.share(at: clock.now) == 1 && clock.waits == [BookOpening.length])
        await opening.run(moves: true)
        #expect(clock.waits.count == 1)
        opening.close()
        #expect(!opening.isOpen && opening.number == 1 && opening.share(at: clock.now) == 0)
        await opening.run(moves: true)
        #expect(opening.isOpen && clock.waits.count == 2)
    }

    @Test func reduceMotionShowsItOpenAtOnce() async {
        let clock = Clock(), opening = opening(clock)
        await opening.run(moves: false)
        #expect(opening.isOpen && clock.waits.isEmpty)
    }

    @Test func oneThatLeftTheScreenGoesOnWhereItWouldBe() async {
        let clock = Clock()
        var leaves = true
        let opening = BookOpening(now: { clock.now }, wait: { left in
            clock.now += min(left, 0.5)
            if leaves { throw CancellationError() }
            clock.waits.append(left)
        })
        await opening.run(moves: true)
        #expect(!opening.isOpen && opening.share(at: clock.now) == BookOpening.share(after: 0.5))
        leaves = false
        await opening.run(moves: true)
        #expect(opening.isOpen && abs(clock.waits[0] - (BookOpening.length - 0.5)) < 1e-6)
    }
}
