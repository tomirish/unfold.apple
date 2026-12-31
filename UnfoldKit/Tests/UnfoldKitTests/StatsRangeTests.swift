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

    private func summary(_ days: [String: Double]?, now: String, hour: Int = 12, today: Double? = nil,
                         firstWeekday: Int = 1) throws -> ListeningSummary {
        var body: [String: Any] = [:]
        body["days"] = days
        body["today"] = today
        let stats = try JSONDecoder().decode(ListeningStats.self, from: try JSONSerialization.data(withJSONObject: body))
        return ListeningSummary(stats: stats, now: Self.moment(now, hour: hour), timeZone: Self.losAngeles, firstWeekday: firstWeekday)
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
        #expect(all.bars.first(where: \.isNow)?.seconds == year.seconds && all.bars.first(where: \.isNow)?.daysHeard == year.daysHeard)
        #expect(year.bars[now.month.month - 1].seconds == month.seconds && year.bars[now.month.month - 1].daysHeard == month.daysHeard)
        for bar in week.bars where bar.first.month == now.month { #expect(month.bars[bar.first.day - 1] == bar) }
    }

    /// A device with a wrong clock files its listening in a year to come.
    @Test func aDayToComeCountsNowhere() throws {
        let summary = try summary(["2026-12-24": 60, "2026-12-26": 600, "2031-01-01": 6000], now: "2026-12-24")
        for range in StatsRange.allCases { #expect(summary.total(of: range)?.seconds == 60, "\(range)") }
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
        #expect(summary.total(of: .all)?.bars.map(\.seconds) == [1110, 1, 0, 0, 0, 0])
        #expect(summary.total(of: .all)?.bars.map(\.first.year) == Array(2026...2031))
    }

    /// The new year starts empty, and the old one is the last with listening.
    @Test func januaryStartsEmpty() throws {
        let summary = try summary(["2026-12-31": 3650], now: "2027-01-01")
        let year = try #require(summary.total(of: .year)), old = try #require(summary.total(of: .year, back: 1))
        #expect(year.first.year == 2027 && year.seconds == 0 && year.bars[0].isNow)
        #expect(old.seconds == 3650 && !old.bars.contains { $0.isNow || $0.isAhead })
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

    /// A bar for each year, and room for the next ones until six are there.
    @Test(arguments: [(2026, 2031), (2025, 2030), (2021, 2026), (2012, 2026)]) func allTimeHasABarForEachYear(first: Int, last: Int) throws {
        let all = try #require(try summary(["\(first)-10-03": 60, "2026-01-01": 30], now: "2026-12-24").total(of: .all))
        #expect(all.piece == .year && all.bars.map(\.first.year) == Array(first...last))
        #expect(all.seconds == 90 && all.busiest?.first.year == first && all.bars.first(where: \.isNow)?.first.year == 2026)
        #expect(all.bars.filter(\.isAhead).count == last - 2026)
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
        #expect([42 * 60, 5400, 7200, 20].map(DurationText.brief) == [hard("42 m"), hard("1 h 30"), hard("2 h"), hard("1 m")])
    }

    // MARK: One book

    @Test func aBooksDaysAreItsBarsHoweverFarApart() throws {
        let summary = try summary(["2026-12-24": 60], now: "2026-12-24")
        let days = [day("2026-10-31"): 600.0, day("2026-11-01"): 1200, day("2026-12-24"): 300]
        let total = summary.total(of: BookDays(days: days, isWhole: true), most: 8)
        #expect(total.piece == .day && total.bars.map(\.first.key) == ["2026-10-31", "2026-11-01", "2026-12-24"] && total.bars.map(\.seconds) == [600, 1200, 300])
        #expect(total.first == day("2026-10-31") && total.last == day("2026-12-24") && total.seconds == 2100 && total.daysHeard == 3)
        #expect(total.bars.map(\.isNow) == [false, false, true] && total.range == nil)
    }

    @Test func daysThatDoNotFitBecomeWeeksAndThenMonths() throws {
        let summary = try summary(["2026-12-24": 60], now: "2026-12-24", firstWeekday: 2)
        func days(_ count: Int) -> BookDays { BookDays(days: Dictionary(uniqueKeysWithValues: (0..<count).map { (day("2026-10-28").adding($0), 60.0) }), isWhole: true) }
        #expect(summary.total(of: days(8), most: 8).piece == .day)
        // Wednesday to Thursday, over the end of the month.
        let weeks = summary.total(of: days(9), most: 8)
        #expect(weeks.piece == .week && weeks.bars.map(\.first.key) == ["2026-10-26", "2026-11-02"] && weeks.bars.map(\.seconds) == [300, 240])
        #expect(weeks.first == day("2026-10-28") && weeks.daysHeard == 9)
        let months = summary.total(of: days(58), most: 8)
        #expect(months.piece == .month && months.bars.map(\.daysHeard) == [4, 30, 24])
        #expect(summary.total(of: BookDays(days: [:], isWhole: true), most: 8).bars.isEmpty)
    }
}
