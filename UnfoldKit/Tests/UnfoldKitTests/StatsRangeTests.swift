import Foundation
import Testing
@testable import UnfoldKit

struct StatsRangeTests {
    private static let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

    /// Noon of this day in Los Angeles, or another hour.
    private static func moment(_ key: String, hour: Int = 12) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = losAngeles
        let day = day(key)
        return calendar.date(from: DateComponents(year: day.year, month: day.month.month, day: day.day, hour: hour))!
    }

    private func summary(_ days: [String: Double]?, finished: [CompletedBook]? = nil, now: String, hour: Int = 12, today: Double? = nil,
                         firstWeekday: Int = 1) throws -> ListeningSummary {
        var body: [String: Any] = [:]
        body["days"] = days
        body["today"] = today
        let stats = try JSONDecoder().decode(ListeningStats.self, from: try JSONSerialization.data(withJSONObject: body))
        return ListeningSummary(stats: stats, finished: finished, now: Self.moment(now, hour: hour), timeZone: Self.losAngeles, firstWeekday: firstWeekday)
    }

    /// Three years up to this day, whole minutes, with days off and no two weeks alike.
    private func history(upTo key: String) -> [String: Double] {
        // Step by step: in one expression it is too much for the compiler on GitHub's runners.
        var days: [String: Double] = [:]
        for ago in 0..<1000 where ago * 7 % 5 != 3 {
            let minutes = ago * 37 % 113 + 1
            days[day(key).adding(-ago).key] = Double(60 * minutes)
        }
        return days
    }

    // MARK: The numbers add up

    @Test(arguments: ["2026-12-24", "2026-12-31", "2027-01-01", "2028-02-29", "2028-12-31"], [1, 2, 7])
    func everyRangeIsTheSumOfItsDays(today: String, firstWeekday: Int) throws {
        let days = history(upTo: today), summary = try summary(days, now: today, firstWeekday: firstWeekday)
        func sum(_ isIn: (CalendarDay) -> Bool) -> Double { days.filter { isIn(day($0.key)) }.reduce(0) { $0 + $1.value } }
        let now = day(today), all = try #require(summary.total(of: .all)), year = try #require(summary.total(of: .year))
        let month = try #require(summary.total(of: .month)), week = try #require(summary.total(of: .week))

        #expect(all.seconds == sum { _ in true } && all.daysHeard == days.count)
        #expect(year.seconds == sum { $0.year == now.year })
        #expect(month.seconds == sum { $0.month == now.month })
        #expect(week.seconds == sum { week.bars[0].first <= $0 && $0 <= now })
        // The same figure from two pages.
        #expect(all.bars.last?.seconds == year.seconds && all.bars.last?.daysHeard == year.daysHeard)
        #expect(year.bars[now.month.month - 1].seconds == month.seconds && year.bars[now.month.month - 1].daysHeard == month.daysHeard)
        #expect(year.seconds == summary.year.seconds && year.daysHeard == summary.year.daysHeard)
        for bar in week.bars where bar.first.month == now.month { #expect(month.bars[bar.first.day - 1] == bar) }
    }

    @Test func booksAreCountedInEveryRangeTheyBelongTo() throws {
        let ends = ["2026-12-24", "2026-12-20", "2026-12-19", "2026-12-01", "2026-11-30", "2026-01-01", "2025-12-31", "2020-05-05"]
        let finished = ends.shuffled().map { CompletedBook(id: $0, at: Self.moment($0, hour: 23)) }
        let summary = try summary(["2026-12-24": 60, "2025-06-01": 60], finished: finished, now: "2026-12-24")
        #expect(summary.total(of: .week)?.finished?.map(\.id) == Array(ends[..<2]))
        #expect(summary.total(of: .month)?.finished?.map(\.id) == Array(ends[..<4]))
        #expect(summary.total(of: .year)?.finished?.map(\.id) == Array(ends[..<6]))
        // One from before the first listening too.
        #expect(summary.total(of: .all)?.finished?.map(\.id) == ends)
        #expect(try self.summary(["2026-12-24": 60], now: "2026-12-24").total(of: .all)?.finished == nil)
    }

    /// A device with a wrong clock files its listening in a year to come.
    @Test func aDayToComeCountsNowhere() throws {
        let summary = try summary(["2026-12-24": 60, "2026-12-26": 600, "2031-01-01": 6000], now: "2026-12-24")
        for range in StatsRange.allCases { #expect(summary.total(of: range)?.seconds == 60, "\(range)") }
        #expect(summary.year.year == 2026 && summary.year.seconds == 60)
    }

    // MARK: Where a range starts and ends

    /// 24 December 2026 is a Thursday.
    @Test(arguments: [(1, "2026-12-20", 4), (2, "2026-12-21", 3), (7, "2026-12-19", 5), (5, "2026-12-24", 0)])
    func theWeekStartsAsThePhoneSays(firstWeekday: Int, first: String, now: Int) throws {
        let bars = try #require(try summary([:], now: "2026-12-24", firstWeekday: firstWeekday).total(of: .week)).bars
        #expect(bars.count == 7 && bars[0].first == day(first) && bars[6].first == day(first).adding(6))
        #expect(bars.firstIndex(where: \.isNow) == now && bars.map(\.isAhead) == (0..<7).map { $0 > now })
    }

    /// The week goes on over New Year, and the month and all time start their new bar.
    @Test func newYear() throws {
        let days: [String: Double] = ["2027-01-01": 1, "2026-12-31": 10, "2026-12-27": 100, "2026-12-26": 1000]
        let summary = try summary(days, now: "2027-01-01")
        #expect(summary.total(of: .week)?.bars.map(\.seconds) == [100, 0, 0, 0, 10, 1, 0])
        #expect(summary.total(of: .month)?.bars.count == 31 && summary.total(of: .month)?.seconds == 1)
        #expect(summary.total(of: .year)?.bars.map(\.seconds) == [1] + Array(repeating: 0, count: 11))
        #expect(summary.total(of: .all)?.bars.map(\.seconds) == [1110, 1])
        #expect(summary.total(of: .all)?.bars.map(\.first.year) == [2026, 2027])
    }

    /// The new year starts empty, and the old one is the last with listening.
    @Test func januaryStartsEmpty() throws {
        let summary = try summary(["2026-12-31": 3650], finished: [CompletedBook(id: "b", at: Self.moment("2026-12-31"))], now: "2027-01-01")
        let year = try #require(summary.total(of: .year)), old = try #require(summary.total(of: .year, back: 1))
        #expect(year.first.year == 2027 && year.seconds == 0 && year.finished?.isEmpty == true && year.bars[0].isNow)
        #expect(old.seconds == 3650 && old.finished?.count == 1 && !old.bars.contains { $0.isNow || $0.isAhead })
        #expect(summary.lastHeard(in: .year) == 1 && summary.lastHeard(in: .month) == 1 && summary.lastHeard(in: .week) == nil)
    }

    // MARK: Back in time

    /// Side by side, with none missing and none twice, they are all there is.
    @Test(arguments: StatsRange.allCases.filter { $0 != .all }, ["2026-12-24", "2027-01-01", "2028-02-29"])
    func goingBackAddsUpToAllThereIs(range: StatsRange, today: String) throws {
        let days = history(upTo: today), summary = try summary(days, now: today, firstWeekday: 2)
        var back = 0, seconds = 0.0, heard = 0, first: CalendarDay?
        while true {
            let total = try #require(summary.total(of: range, back: back))
            #expect(first == nil || total.last.adding(1) == first)
            first = total.first
            seconds += total.seconds
            heard += total.daysHeard
            guard summary.hasEarlier(than: back, in: range) else { break }
            back += 1
        }
        #expect(seconds == summary.total(of: .all)?.seconds && heard == days.count)
        #expect(!summary.hasEarlier(than: 0, in: .all) && summary.comparison(of: .all) == nil)
    }

    /// Listening that began on the first day of a range has nothing before it.
    @Test func theFirstDayIsNotAnEarlierRange() throws {
        let summary = try summary(["2026-01-01": 60, "2026-12-01": 60, "2026-12-24": 60], now: "2026-12-24")
        #expect(!summary.hasEarlier(than: 0, in: .year) && !summary.hasEarlier(than: 11, in: .month) && summary.hasEarlier(than: 10, in: .month))
        #expect(summary.comparison(of: .year) == nil)
    }

    @Test func aDayIsInItsWeekMonthAndYear() throws {
        let summary = try summary(["2024-02-29": 60], now: "2027-01-01")
        #expect(summary.back(to: day("2027-01-01"), in: .week) == 0 && summary.back(to: day("2026-12-27"), in: .week) == 0)
        #expect(summary.back(to: day("2026-12-26"), in: .week) == 1 && summary.back(to: day("2026-12-31"), in: .month) == 1)
        #expect(summary.back(to: day("2026-12-31"), in: .year) == 1 && summary.back(to: day("2024-02-29"), in: .month) == 35)
        #expect(summary.back(to: day("2024-02-29"), in: .all) == 0)
    }

    @Test func theLastOneWithListeningIsFoundOverAGap() throws {
        let summary = try summary(["2026-11-10": 60, "2025-03-01": 60], now: "2026-12-24")
        #expect(summary.lastHeard(in: .week) == 6 && summary.total(of: .week, back: 6)?.seconds == 60)
        #expect(summary.lastHeard(in: .month) == 1 && summary.lastHeard(in: .year) == 1 && summary.lastHeard(in: .all) == nil)
        #expect(try self.summary(["2026-12-24": 60], now: "2026-12-24").lastHeard(in: .week) == nil)
    }

    /// 24 December 2026 is a Thursday: last week counts up to its Thursday, and a week that is over has all of it.
    @Test func aWeekIsComparedWithTheSameDays() throws {
        let days: [String: Double] = ["2026-12-24": 1000, "2026-12-13": 100, "2026-12-17": 10, "2026-12-18": 1, "2026-12-12": 5000]
        let summary = try summary(days, now: "2026-12-24")
        #expect(summary.comparison(of: .week) == RangeComparison(more: 890, until: day("2026-12-17")))
        #expect(summary.comparison(of: .week, back: 1) == RangeComparison(more: 111 - 5000, until: nil))
        #expect(summary.comparison(of: .week, back: 2) == nil)
        // On its last day a week is whole.
        #expect(try self.summary(days.merging(["2026-12-26": 1]) { $1 }, now: "2026-12-26").comparison(of: .week)?.until == nil)
    }

    @Test(arguments: [("2027-03-30", "2027-02-10", nil), ("2027-03-28", "2027-02-10", nil), ("2027-03-27", "2027-02-10", "2027-02-27"),
                      ("2027-01-15", "2026-12-10", "2026-12-15")] as [(String, String, String?)])
    func aMonthIsComparedUpToTheSameDate(today: String, heard: String, until: String?) throws {
        let comparison = try #require(try summary([today: 100, heard: 30], now: today).comparison(of: .month))
        #expect(comparison == RangeComparison(more: 70, until: until.map { day($0) }))
    }

    @Test func aYearIsComparedUpToTheSameDate() throws {
        let days: [String: Double] = ["2028-02-29": 100, "2027-02-28": 30, "2027-03-01": 9]
        #expect(try summary(days, now: "2028-02-29").comparison(of: .year) == RangeComparison(more: 70, until: day("2027-02-28")))
        #expect(try summary(days, now: "2028-12-31").comparison(of: .year) == RangeComparison(more: 61, until: nil))
    }

    /// Eleven at night on New Year's Eve in Los Angeles, and the server's clock is in the new year.
    @Test func aServerAlreadyInTheNewYear() throws {
        let summary = try summary(["2027-01-01": 600, "2026-12-31": 60], now: "2026-12-31", hour: 23, today: 600)
        #expect(summary.today == day("2027-01-01"))
        #expect(summary.total(of: .year)?.seconds == 600 && summary.total(of: .month)?.seconds == 600 && summary.total(of: .week)?.seconds == 660)
    }

    @Test(arguments: [("2028-02-10", 29), ("2027-02-10", 28), ("2027-04-10", 30)]) func aMonthHasItsOwnLength(now: String, days: Int) throws {
        let bars = try #require(try summary([:], now: now).total(of: .month)).bars
        #expect(bars.count == days && bars.map(\.first.day) == Array(1...days))
    }

    @Test func theFirstYearOfAllTimeIsShownByItsMonths() throws {
        let first = try #require(try summary(["2026-10-03": 60], now: "2026-12-24").total(of: .all))
        #expect(first.piece == .month && first.bars.count == 12)
        let second = try #require(try summary(["2025-10-03": 60], now: "2026-12-24").total(of: .all))
        #expect(second.piece == .year && second.bars.map(\.seconds) == [60, 0])
    }

    // MARK: The figures

    @Test func theAverageCountsTheDaysThatHaveBeen() throws {
        // Sunday to Thursday.
        #expect(try summary(["2026-12-20": 500, "2025-01-01": 9], now: "2026-12-24").total(of: .week)?.average == 100)
        // It began on Tuesday, not at the start of the week, the month or the year.
        let new = try summary(["2026-12-22": 300], now: "2026-12-24")
        for range in StatsRange.allCases { #expect(new.total(of: range)?.average == 100, "\(range)") }
        // A year that is over has all its days.
        #expect(try summary(["2025-01-01": 1, "2026-12-31": 364], now: "2027-01-01").total(of: .year, back: 1)?.average == 364.0 / 365)
        #expect(try summary([:], now: "2026-12-24").total(of: .week)?.average == 0)
    }

    @Test func theBestRunIsWithinTheRange() throws {
        let days = Dictionary(uniqueKeysWithValues: (0..<10).map { (day("2025-12-26").adding($0).key, 60.0) } + (0..<3).map { (day("2026-05-01").adding($0).key, 60.0) })
        let summary = try summary(days, now: "2026-12-24")
        #expect(summary.total(of: .all)?.best == Streak(days: 10, end: day("2026-01-04")))
        #expect(summary.total(of: .year)?.best == Streak(days: 4, end: day("2026-01-04")))
        #expect(summary.total(of: .week)?.best == nil)
    }

    @Test func theHighestBarIsWhole() throws {
        let week = try #require(try summary(["2026-12-20": 30, "2026-12-22": 120], now: "2026-12-24").total(of: .week))
        #expect(week.heights == [0.25, 0, 1, 0, 0, 0, 0] && week.busiest?.first == day("2026-12-22"))
        let none = try #require(try summary([:], now: "2026-12-24").total(of: .week))
        #expect(none.heights == Array(repeating: 0, count: 7) && none.busiest == nil)
    }

    @Test func withoutDaysThereIsNoRange() throws {
        #expect(try summary(nil, now: "2026-12-24").total(of: .year) == nil)
    }

    @Test func timesOverTheBarsAreBrief() {
        #expect([42 * 60, 5400, 7200, 20].map(DurationText.brief) == ["42 m", "1 h 30", "2 h", "1 m"])
    }
}

struct StatsBookTests {
    /// The narrowest iPhone, an iPhone, an open Duo with its crease beside the middle, an iPad; each with a
    /// week, two months, a year and all time.
    static let books = [(288.0, 144.0, 18.0), (370, 185, 20), (850, 459, 20), (968, 484, 28)].flatMap { width, crease, name in
        [(7, true, false), (28, false, false), (31, false, false), (12, false, true), (2, true, false), (15, true, false)].map { count, hasTimes, hasMonths in
            StatsBook(width: width, crease: crease, name: name, count: count, hasTimes: hasTimes, hasMonths: hasMonths)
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

    @Test(arguments: books) func theMonthsLieUnderTheBars(book: StatsBook) {
        #expect(book.top >= YearBook.lean && book.base > book.top + 60 && book.height > book.base + 18)
        if let months = book.months {
            #expect((1...12).allSatisfy { months.place(ofMonth: $0).minY > book.base + 18 && months.place(ofMonth: $0).maxY < book.height })
        }
    }
}

@MainActor
struct StatsPickTests {
    private let defaults = UserDefaults(suiteName: "unfold-stats-\(UUID().uuidString)")!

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
