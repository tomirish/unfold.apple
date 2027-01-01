import Foundation
import Testing
@testable import UnfoldKit

struct StatsBookTests {
    /// The narrowest iPhone, an iPhone, an open Duo with its crease beside the middle, an iPad; each with a
    /// week, two months, a year and all time.
    static let books = [(288.0, 144.0, 18.0), (370, 185, 20), (850, 459, 20), (968, 484, 28)].flatMap { width, crease, name in
        [(7, true), (28, false), (31, false), (12, true), (2, true), (15, true)].map { count, hasTimes in
            StatsBook(width: width, crease: crease, name: name, count: count, hasTimes: hasTimes)
        }
    }

    @Test(arguments: books) func everyBarStandsOnItsPageAndNoneInTheFold(book: StatsBook) {
        let slots = (0..<book.count).map(book.slot)
        #expect(slots[..<book.left].allSatisfy { $0.lowerBound > 0 && $0.upperBound <= book.crease - 17.9 })
        #expect(slots[book.left...].allSatisfy { $0.lowerBound >= book.crease + 17.9 && $0.upperBound < book.width })
        #expect(zip(slots, slots.dropFirst()).allSatisfy { $1.lowerBound >= $0.upperBound - 1e-9 })
        #expect(slots.allSatisfy { $0.upperBound - $0.lowerBound > book.barWidth } && book.barWidth > 2)
        #expect(book.left - (book.count - book.left) <= 1)
    }

    @Test(arguments: books) func aFingerMeansTheBarItIsOver(book: StatsBook) {
        for index in 0..<book.count {
            let slot = book.slot(index)
            #expect(book.bar(at: (slot.lowerBound + slot.upperBound) / 2) == index)
        }
        // In the margins the nearest one, and beside the fold the one on its own page.
        #expect(book.bar(at: 0) == 0 && book.bar(at: book.width) == book.count - 1)
        #expect(book.bar(at: book.crease - 1) == book.left - 1 && book.bar(at: book.crease + 1) == book.left)
    }

    @Test(arguments: books) func thereIsRoomForBarsAndWords(book: StatsBook) {
        #expect(book.top >= StatsBook.lean && book.base > book.top + 60 && book.height > book.base + 18)
    }
}

@MainActor
struct StatsPickTests {
    private let defaults = MemoryDefaults()

    private func model(days: Int) async throws -> StatsModel {
        let today = day("2026-12-24")
        let heard = Dictionary(uniqueKeysWithValues: (0..<days).map { (today.adding(-$0).key, 60.0) })
        let body = try JSONSerialization.data(withJSONObject: ["days": heard, "totalTime": 1])
        let net = FakeTransport { HTTPResponse(status: 200, body: $0.path == "/api/me" ? Data("{}".utf8) : body) }
        let client = ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net), transport: net)
        let model = StatsModel(api: client, timeZone: .gmt, firstWeekday: 1, defaults: defaults) { today.date }
        await model.load()
        return model
    }

    @Test func aNewListenerStartsWithTheWeekAndOthersWithTheYear() async throws {
        #expect(try await model(days: 6).range == .week)
        #expect(try await model(days: 7).range == .year)
    }

    @Test func theLastOnePickedIsKept() async throws {
        let model = try await model(days: 40)
        model.pick(.month)
        #expect(model.range == .month)
        #expect(try await self.model(days: 40).range == .month)
        #expect(try await self.model(days: 3).range == .month)
    }
}

@MainActor
struct BookOpeningTests {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1000)
        var waits: [TimeInterval] = []
        /// The screen it plays on goes away.
        var leaves = false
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
        clock.leaves = true
        let opening = BookOpening(now: { clock.now }, wait: { left in
            clock.now += min(left, 0.5)
            if clock.leaves { throw CancellationError() }
            clock.waits.append(left)
        })
        await opening.run(moves: true)
        #expect(!opening.isOpen && opening.share(at: clock.now) == BookOpening.share(after: 0.5))
        clock.leaves = false
        await opening.run(moves: true)
        #expect(opening.isOpen && abs(clock.waits[0] - (BookOpening.length - 0.5)) < 1e-6)
    }
}
