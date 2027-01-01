import Foundation
import Testing
@testable import UnfoldKit

private func client(_ net: FakeTransport) -> ABSClient {
    ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
              transport: net)
}

/// A day from its key: "2026-12-23".
func day(_ key: String) -> CalendarDay { CalendarDay(key: key)! }

struct CalendarDayTests {
    @Test func readsAndWritesTheServersKeys() {
        #expect(CalendarDay(key: "2026-03-09")?.key == "2026-03-09")
        for odd in ["", "2026", "2026-13-01", "2026-02-30", "2026-00-10", "yesterday", "2026-1-1-1"] {
            #expect(CalendarDay(key: odd) == nil, "\(odd)")
        }
    }

    @Test func aDayWrittenTwoWaysIsOneDay() throws {
        let stats = try JSONDecoder().decode(ListeningStats.self, from: Data(#"{"days":{"2026-1-1":60,"2026-01-01":30}}"#.utf8))
        #expect(stats.days == [day("2026-01-01"): 90])
    }

    @Test func stepsOverMonthsYearsAndLeapDays() {
        #expect(day("2026-12-31").adding(1) == day("2027-01-01"))
        #expect(day("2028-02-28").adding(1) == day("2028-02-29"))
        #expect(day("2026-01-01").adding(-1) == day("2025-12-31"))
        #expect(day("2026-01-01") > day("2025-12-31"))
    }

    @Test func aDayStartsWhenItDoesInItsTimeZone() {
        let instant = Date(timeIntervalSince1970: 1_798_081_200) // 2026-12-24 03:00 UTC
        #expect(CalendarDay(instant, in: TimeZone(identifier: "America/Los_Angeles")!) == day("2026-12-23"))
        #expect(CalendarDay(instant, in: TimeZone(identifier: "Asia/Tokyo")!) == day("2026-12-24"))
    }

    @Test func monthsKnowTheirDaysAndNeighbours() {
        let february = CalendarMonth(year: 2028, month: 2)
        #expect(february.length == 29)
        #expect(february.adding(-2) == CalendarMonth(year: 2027, month: 12))
        #expect(february.adding(11) == CalendarMonth(year: 2029, month: 1))
        #expect(day("2028-02-29").month == february)
    }
}

struct StatsDecodingTests {
    @Test func decodesTheRecordedStats() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("listening-stats")) }
        let stats = try await client(net).listeningStats()
        #expect(net.requests.first?.path == "/api/me/listening-stats")
        #expect(stats.totalTime == 61.5)
        #expect(stats.days == [day("2026-12-21"): 61.5])
        #expect(stats.items == [ListenedItem(id: "0e2e3f90-fccd-4b3d-8d8c-d001f8da2473", title: "Three Parts", isPodcast: false, seconds: 61.5)])
        #expect(stats.recentSessions.first?.itemID == stats.items?.first?.id)
    }

    private func decode(_ json: String) throws -> ListeningStats {
        try JSONDecoder().decode(ListeningStats.self, from: Data(json.utf8))
    }

    @Test func aMissingFieldIsAbsentNotZero() throws {
        let stats = try decode("{}")
        #expect(stats.totalTime == nil)
        #expect(stats.today == nil)
        #expect(stats.days == nil)
        #expect(stats.items == nil)
        #expect(stats.recentSessions.isEmpty)
    }

    /// The server files listening without a book under "null", and old rows can lack anything.
    @Test func oddRowsCostOnlyThemselves() throws {
        let stats = try decode(#"""
        {"totalTime":100,"days":{"2026-12-21":60,"null":5,"2026-12-20":null},
         "items":{"null":{"id":null,"timeListening":5,"mediaMetadata":null},
                  "b1":{"id":"b1","timeListening":60,"mediaMetadata":{"title":"One","authors":[{"name":"A"},{"name":"B"}]}},
                  "b2":{"id":"b2","timeListening":30,"mediaMetadata":null},
                  "b3":"what"},
         "recentSessions":[{"libraryItemId":"b1","updatedAt":1796256000000},{"nothing":true},"what"]}
        """#)
        #expect(stats.days == [day("2026-12-21"): 60])
        #expect(stats.items == [ListenedItem(id: "b1", title: "One", isPodcast: false, seconds: 60),
                                ListenedItem(id: "b2", title: "Untitled", isPodcast: false, seconds: 30)])
        #expect(stats.recentSessions.map(\.itemID) == ["b1", nil])
    }

    /// A podcast's details have one `author` and a feed; a book's have a list of `authors`.
    @Test func knowsAPodcastFromABook() throws {
        let stats = try decode(#"""
        {"items":{"p1":{"id":"p1","timeListening":60,"mediaMetadata":{"title":"The Tide Table","author":"Example Radio","feedUrl":"https://example.com/feed"}}}}
        """#)
        #expect(stats.items == [ListenedItem(id: "p1", title: "The Tide Table", isPodcast: true, seconds: 60)])
    }

}

struct ListeningSummaryTests {
    private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

    /// Noon on 23 December 2026, a Wednesday, in Los Angeles.
    private var now: Date { at("2026-12-23") }
    private func at(_ key: String, hour: Double = 12) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = losAngeles
        let day = day(key)
        return calendar.date(from: DateComponents(year: day.year, month: day.month.month, day: day.day))!.addingTimeInterval(hour * 3600)
    }

    private func stats(_ days: [String: Double]?, total: Double? = nil, today: Double? = nil, items: [[String: Any]] = []) throws -> ListeningStats {
        var body: [String: Any] = ["items": Dictionary(uniqueKeysWithValues: items.map { ($0["id"] as! String, $0) })]
        body["days"] = days
        body["totalTime"] = total
        body["today"] = today
        return try JSONDecoder().decode(ListeningStats.self, from: try JSONSerialization.data(withJSONObject: body))
    }

    private func summary(_ days: [String: Double]?, total: Double? = nil, today: Double? = nil,
                         now: Date? = nil, firstWeekday: Int = 1) throws -> ListeningSummary {
        ListeningSummary(stats: try stats(days, total: total, today: today), now: now ?? self.now,
                         timeZone: losAngeles, firstWeekday: firstWeekday)
    }

    private func run(_ from: String, _ count: Int, seconds: Double = 60) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: (0..<count).map { (day(from).adding($0).key, seconds) })
    }

    // MARK: New Year

    @Test func newYear() throws {
        let summary = try summary(["2027-01-01": 1, "2026-12-31": 10, "2026-12-27": 100, "2026-12-26": 1000],
                                  now: at("2027-01-01"))
        #expect(summary.streak == 2)
        #expect(summary.since == day("2026-12-26"))
    }

    // MARK: Which day it is on the server

    /// Eleven at night in Los Angeles; the server, on UTC, is on tomorrow already.
    @Test func aServerAheadOfTheListener() throws {
        let summary = try summary(["2026-12-24": 600, "2026-12-23": 60], today: 600, now: at("2026-12-23", hour: 23))
        #expect(summary.today == day("2026-12-24"))
        #expect(summary.todaySeconds == 600)
        #expect(summary.streak == 2)
        #expect(summary.total(of: .week)?.bars.first(where: \.isNow)?.seconds == 600)
    }

    /// Ahead, and nothing heard yet on the server's new day.
    @Test func aServerAheadWithNothingTodayYet() throws {
        let summary = try summary(["2026-12-23": 60], today: 0, now: at("2026-12-23", hour: 23))
        #expect(summary.today == day("2026-12-24"))
        #expect(summary.streak == 1)
    }

    @Test func aServerBehindTheListener() throws {
        let summary = try summary(["2026-12-22": 600, "2026-12-21": 60], today: 600, now: at("2026-12-23", hour: 1))
        #expect(summary.today == day("2026-12-22"))
        #expect(summary.streak == 2)
    }

    @Test func withoutTheServersTodayTheListenersIsUsed() throws {
        let summary = try summary(["2026-12-22": 600])
        #expect(summary.today == day("2026-12-23"))
        #expect(summary.todaySeconds == nil)
        #expect(try self.summary(["2026-12-24": 600]).today == day("2026-12-24"))
    }

    // MARK: Days in a row

    @Test func aStreakLastsUntilTodayIsOver() throws {
        #expect(try summary(["2026-12-23": 10, "2026-12-22": 10, "2026-12-20": 10]).streak == 2)
        #expect(try summary(["2026-12-22": 10, "2026-12-21": 10]).streak == 2)
        #expect(try summary(["2026-12-21": 10]).streak == 0)
    }

    @Test func aStreakRunsOverNewYearAndPastAYear() throws {
        #expect(try summary(run("2025-06-01", 571)).streak == 571)
    }

    // MARK: Missing pieces

    @Test func whatTheServerLeftOutIsAbsent() throws {
        let summary = try summary(nil)
        #expect(summary.total == nil)
        #expect(summary.todaySeconds == nil)
        #expect(summary.streak == nil)
        #expect(summary.since == nil)
        #expect(StatsRange.allCases.allSatisfy { summary.total(of: $0) == nil })
    }

    @Test func nothingHeardYet() throws {
        #expect(try summary([:], total: 0, today: 0).isEmpty)
        #expect(try !summary(["2026-12-23": 5], total: 5, today: 5).isEmpty)
        #expect(try !summary(nil).isEmpty)
    }
}

@MainActor
struct StatsModelTests {
    private func model(_ net: FakeTransport) -> StatsModel {
        StatsModel(api: client(net), timeZone: TimeZone(identifier: "UTC")!) { Date(timeIntervalSince1970: 1_797_854_400) }
    }

    /// The server reads all the listening there is for each answer.
    @Test func isAskedForOnceAVisit() async {
        let calls = Counter(), clock = TestClock()
        let net = FakeTransport { request in
            _ = calls.next()
            return HTTPResponse(status: 200, body: try Fixture.data("listening-stats"))
        }
        let model = StatsModel(api: client(net), timeZone: TimeZone(identifier: "UTC")!) { clock.date }
        await model.open()
        // Back from a month, and from another tab.
        clock.advance(60)
        await model.open()
        #expect(calls.next() == 2)
        // The tab stays there for days.
        clock.advance(3600)
        await model.open()
        #expect(calls.next() == 4)
    }

    /// Profile and Listening Stats on top of it ask in the same moment, and the first is gone before the answer.
    @Test func asksOnceForTwoPages() async {
        let calls = Counter()
        let model = model(FakeTransport { _ in
            _ = calls.next()
            return HTTPResponse(status: 200, body: try Fixture.data("listening-stats"))
        })
        let pages = (0..<2).map { _ in Task { await model.open() } }
        pages[0].cancel()
        for page in pages { await page.value }
        #expect(calls.next() == 2 && model.stats != nil && model.error == nil)
        // The next one is a new one.
        await model.load()
        #expect(calls.next() == 4)
    }

    @Test func aFailedRefreshKeepsWhatWasThere() async {
        let calls = Counter()
        let net = FakeTransport { request in
            guard calls.next() == 1 else { throw URLError(.notConnectedToInternet) }
            return HTTPResponse(status: 200, body: try Fixture.data("listening-stats"))
        }
        let model = model(net)
        await model.load()
        await model.load()
        #expect(model.stats?.totalTime == 61.5)
        #expect(model.error == .offline)
    }
}

struct SpokenDurationTests {
    @Test func saysTheWords() {
        #expect(DurationText.spoken(18 * 3600 + 240) == "18 hours, 4 minutes")
        #expect(DurationText.spoken(3660) == "1 hour, 1 minute")
        #expect(DurationText.spoken(7200) == "2 hours")
        #expect(DurationText.spoken(0) == "0 minutes")
        #expect(DurationText.spoken(5) == "1 minute")
    }

    @Test func shortIsForTightPlaces() {
        #expect(DurationText.short(16260) == hard("4 h 31 m"))
        #expect(DurationText.short(2520) == hard("42 min"))
        #expect(DurationText.short(7200) == hard("2 h"))
    }
}
