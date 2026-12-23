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
        #expect(february.days.count == 29)
        #expect(february.adding(-2) == CalendarMonth(year: 2027, month: 12))
        #expect(february.adding(11) == CalendarMonth(year: 2029, month: 1))
        #expect(day("2028-02-29").month == february)
    }

    /// December 2026 starts on a Tuesday.
    @Test func blanksBeforeTheFirstFollowTheWeeksFirstDay() {
        let december = CalendarMonth(year: 2026, month: 12)
        #expect(december.blanks(firstWeekday: 1) == 2)
        #expect(december.blanks(firstWeekday: 2) == 1)
        #expect(december.blanks(firstWeekday: 7) == 3)
        #expect(december.blanks(firstWeekday: 3) == 0)
    }
}

struct StatsDecodingTests {
    @Test func decodesTheRecordedStats() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("listening-stats")) }
        let stats = try await client(net).listeningStats()
        #expect(net.requests.first?.path == "/api/me/listening-stats")
        #expect(stats.totalTime == 61.5)
        #expect(stats.days == [day("2026-12-21"): 61.5])
        #expect(stats.items == [ListenedItem(id: "0e2e3f90-fccd-4b3d-8d8c-d001f8da2473", title: "Three Parts",
                                             author: "Ben Example", isPodcast: false, seconds: 61.5)])
        #expect(stats.recentSessions.first?.displayTitle == "Three Parts")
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
         "recentSessions":[{"id":"s1","timeListening":3},{"nothing":true}]}
        """#)
        #expect(stats.days == [day("2026-12-21"): 60])
        #expect(stats.items == [ListenedItem(id: "b1", title: "One", author: "A, B", isPodcast: false, seconds: 60),
                                ListenedItem(id: "b2", title: "Untitled", author: "", isPodcast: false, seconds: 30)])
        #expect(stats.recentSessions.map(\.id) == ["s1"])
    }

    /// A podcast's details have one `author` and a feed; a book's have a list of `authors`.
    @Test func knowsAPodcastFromABook() throws {
        let stats = try decode(#"""
        {"items":{"p1":{"id":"p1","timeListening":60,"mediaMetadata":{"title":"The Tide Table","author":"Example Radio","feedUrl":"https://example.com/feed"}}}}
        """#)
        #expect(stats.items == [ListenedItem(id: "p1", title: "The Tide Table", author: "Example Radio", isPodcast: true, seconds: 60)])
    }

    @Test func readsCompletedBooksFromMe() async throws {
        let net = FakeTransport { _ in
            HTTPResponse(status: 200, body: Data(#"""
            {"mediaProgress":[
              {"libraryItemId":"b1","isFinished":true,"finishedAt":1796256000000,"mediaItemType":"book","episodeId":null},
              {"libraryItemId":"b2","isFinished":false,"finishedAt":null},
              {"libraryItemId":"b3","isFinished":true,"finishedAt":null},
              {"libraryItemId":null,"isFinished":true,"finishedAt":1796256000000},
              {"libraryItemId":"p1","isFinished":true,"finishedAt":1796256000000,"mediaItemType":"podcastEpisode","episodeId":"e1"},
              "odd"]}
            """#.utf8))
        }
        let finished = try await client(net).finishedBooks()
        #expect(net.requests.first?.path == "/api/me")
        #expect(finished == [CompletedBook(id: "b1", at: Date(timeIntervalSince1970: 1_796_256_000))])
    }

    @Test func noProgressAtAllIsUnknownNotNothingFinished() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data("{}".utf8)) }
        #expect(try await client(net).finishedBooks() == nil)
    }
}

struct TimeStepsTests {
    private func starts(_ minutes: [Double]) -> [Double] { TimeSteps(days: minutes.map { $0 * 60 }).starts.map { $0 / 60 } }

    @Test func areTheListenersOwnQuartersRoundedToPlainTimes() {
        #expect(starts([12, 28, 33, 55, 63, 110, 124, 190]) == [30, 60, 120])
        #expect(starts([3, 4, 5, 6, 9, 10, 11, 14]) == [5, 10])
    }

    @Test func daysAllAlikeMakeOneStep() {
        #expect(starts([60, 60, 60, 60]) == [60])
    }

    @Test func aDayFallsInTheStepItReaches() {
        let steps = TimeSteps(starts: [1800, 3600, 7200])
        let days: [Double] = [0, 60, 1740, 1800, 7140, 7200, 60000]
        #expect(days.map(steps.level) == [0, 1, 1, 2, 3, 4, 4])
        #expect(steps.count == 4)
    }

    /// A day the screen calls "30 min" is never coloured as under 30 min.
    @Test func theColourAgreesWithTheRoundedTime() {
        let steps = TimeSteps(starts: [1800])
        #expect(DurationText.length(1780) == "30 min")
        #expect(steps.level(1780) == 2)
    }

    @Test func theKeySaysTheRealTimes() {
        #expect(TimeSteps(starts: [1800, 3600, 7200]).key == ["under 30 min", "30 min", "1 h", "2 h or more"])
        #expect(TimeSteps(starts: [900, 5400]).key == ["under 15 min", "15 min", "90 min or more"])
        #expect(TimeSteps(starts: []).key == [])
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

    private func summary(_ days: [String: Double]?, total: Double? = nil, today: Double? = nil, finished: [CompletedBook]? = [],
                         now: Date? = nil, firstWeekday: Int = 1) throws -> ListeningSummary {
        ListeningSummary(stats: try stats(days, total: total, today: today), finished: finished, now: now ?? self.now,
                         timeZone: losAngeles, firstWeekday: firstWeekday)
    }

    private func run(_ from: String, _ count: Int, seconds: Double = 60) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: (0..<count).map { (day(from).adding($0).key, seconds) })
    }

    // MARK: Week and month

    @Test func theWeekStartsWhereTheListenersDoes() throws {
        let days: [String: Double] = ["2026-12-23": 1, "2026-12-21": 10, "2026-12-20": 100, "2026-12-19": 1000]
        #expect(try summary(days, firstWeekday: 1).week == 111) // from Sunday
        #expect(try summary(days, firstWeekday: 2).week == 11) // from Monday
        #expect(try summary(days, firstWeekday: 7).week == 1111) // from Saturday
        #expect(try summary(days, firstWeekday: 4).week == 1) // from today itself
    }

    @Test func theMonthIsThisMonthOnly() throws {
        #expect(try summary(["2026-12-23": 1, "2026-12-01": 10, "2026-11-30": 100, "2025-12-10": 1000]).month == 11)
    }

    /// The week carries on over New Year; the month and the year do not.
    @Test func newYear() throws {
        let summary = try summary(["2027-01-01": 1, "2026-12-31": 10, "2026-12-27": 100, "2026-12-26": 1000],
                                  now: at("2027-01-01"))
        #expect(summary.week == 111)
        #expect(summary.month == 1)
        #expect(summary.streak == 2)
        #expect(summary.year.year == 2027)
        #expect(summary.year.seconds == 1)
        #expect(summary.since == day("2026-12-26"))
    }

    /// On New Year's morning, before any listening, the year on show is still the one just heard.
    @Test func theOldYearStaysUntilTheNewOneHasListening() throws {
        #expect(try summary(run("2026-12-01", 31), now: at("2027-01-01")).year.year == 2026)
        #expect(try summary([:], now: at("2027-01-01")).year.year == 2027)
    }

    // MARK: Which day it is on the server

    /// Eleven at night in Los Angeles; the server, on UTC, is on tomorrow already.
    @Test func aServerAheadOfTheListener() throws {
        let summary = try summary(["2026-12-24": 600, "2026-12-23": 60], today: 600, now: at("2026-12-23", hour: 23))
        #expect(summary.today == day("2026-12-24"))
        #expect(summary.todaySeconds == 600)
        #expect(summary.week == 660)
        #expect(summary.streak == 2)
        #expect(summary.recentDays.last == DayTotal(day: day("2026-12-24"), seconds: 600))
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

    @Test func theBestStreakShowsOnceItBeatsThisOne() throws {
        let best = try summary(run("2026-08-10", 5).merging(run("2026-12-21", 3)) { a, _ in a })
        #expect(best.streak == 3)
        #expect(best.best == Streak(days: 5, end: day("2026-08-14")))
        #expect(try summary(run("2026-08-10", 3).merging(run("2026-12-21", 3)) { a, _ in a }).best == nil)
        #expect(try summary(run("2026-12-21", 3)).best == nil)
    }

    @Test func aStreakRunsOverNewYearAndPastAYear() throws {
        #expect(try summary(run("2025-12-30", 4)).best == Streak(days: 4, end: day("2026-01-02")))
        #expect(try summary(run("2025-06-01", 571)).streak == 571)
    }

    // MARK: The bars

    @Test func thirtyDaysOnceThereAreSevenToShow() throws {
        let summary = try summary(run("2026-12-05", 1, seconds: 9000).merging(run("2026-12-15", 6)) { a, _ in a })
        #expect(!summary.isNew)
        #expect(summary.recentDays.count == 30)
        #expect(summary.recentDays.first?.day == day("2026-11-24"))
        #expect(summary.busiest == DayTotal(day: day("2026-12-05"), seconds: 9000))
    }

    @Test func aNewListenerHasSevenDays() throws {
        let summary = try summary(run("2026-12-18", 6))
        #expect(summary.isNew)
        #expect(summary.recentDays.map(\.seconds) == [0, 60, 60, 60, 60, 60, 60])
    }

    @Test func nothingInThirtyDaysHasNoBusiestDay() throws {
        #expect(try summary(run("2026-01-01", 9)).busiest == nil)
    }

    // MARK: The year

    @Test func theYearHasTwelveMonths() throws {
        let year = try summary(run("2026-01-30", 5).merging(["2025-12-31": 7, "2026-12-23": 30]) { a, _ in a }).year
        #expect(year.months.count == 12)
        #expect(year.months[0].seconds == 120)
        #expect(year.months[1].daysHeard == 3)
        #expect(year.months[1].days.count == 28)
        #expect(year.months[11].seconds == 30)
        #expect(year.seconds == 330)
    }

    @Test func finishedBooksAreThisYearsNewestFirst() throws {
        let finished = [CompletedBook(id: "old", at: at("2025-12-31", hour: 23)), CompletedBook(id: "first", at: at("2026-01-01", hour: 0.5)),
                        CompletedBook(id: "late", at: at("2026-12-03"))]
        let summary = try summary(run("2026-01-01", 9), finished: finished)
        #expect(summary.finished?.map(\.id) == ["late", "first"])
        #expect(summary.day(of: finished[1]) == day("2026-01-01"))
        #expect(try self.summary([:], finished: nil).finished == nil)
    }

    // MARK: Missing pieces

    @Test func whatTheServerLeftOutIsAbsent() throws {
        let summary = try summary(nil)
        #expect(summary.total == nil)
        #expect(summary.todaySeconds == nil)
        #expect(summary.week == nil)
        #expect(summary.month == nil)
        #expect(summary.streak == nil)
        #expect(summary.best == nil)
        #expect(summary.since == nil)
        #expect(summary.recentDays.isEmpty)
        #expect(!summary.showsYear)
    }

    @Test func nothingHeardYet() throws {
        #expect(try summary([:], total: 0, today: 0).isEmpty)
        #expect(try !summary(["2026-12-23": 5], total: 5, today: 5).isEmpty)
        #expect(try !summary(nil).isEmpty)
    }

    @Test func mostListenedIsLongestFirstAndFive() throws {
        let items = (1...7).map { ["id": "b\($0)", "timeListening": Double($0 % 6) * 100] as [String: Any] }
        let summary = ListeningSummary(stats: try stats([:], items: items), finished: [], now: now, timeZone: losAngeles, firstWeekday: 1)
        #expect(summary.top.map(\.id) == ["b5", "b4", "b3", "b2", "b1"])
    }
}

@MainActor
struct StatsModelTests {
    private func model(_ net: FakeTransport) -> StatsModel {
        StatsModel(api: client(net), timeZone: TimeZone(identifier: "UTC")!, firstWeekday: 1) { Date(timeIntervalSince1970: 1_797_854_400) }
    }

    @Test func loadsBothAnswers() async {
        let model = model(.routes(["/api/me/listening-stats": (200, "listening-stats"), "/api/me": (200, "me")]))
        await model.load()
        #expect(model.summary?.total == 61.5)
        #expect(model.summary?.finished != nil)
        #expect(model.error == nil)
    }

    /// The server reads all the listening there is for each answer.
    @Test func isAskedForOnceAVisit() async {
        let calls = Counter(), clock = TestClock()
        let net = FakeTransport { request in
            if request.path == "/api/me" { return HTTPResponse(status: 200, body: try Fixture.data("me")) }
            _ = calls.next()
            return HTTPResponse(status: 200, body: try Fixture.data("listening-stats"))
        }
        let model = StatsModel(api: client(net), timeZone: TimeZone(identifier: "UTC")!, firstWeekday: 1) { clock.date }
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

    /// Without the finished books the rest still shows.
    @Test func theYearInReviewIsAllThatIsLostWithoutProgress() async {
        let model = model(.routes(["/api/me/listening-stats": (200, "listening-stats")]))
        await model.load()
        #expect(model.summary?.total == 61.5)
        #expect(model.summary?.finished == nil)
        #expect(model.error == nil)
    }

    @Test func aFailedRefreshKeepsWhatWasThere() async {
        let calls = Counter()
        let net = FakeTransport { request in
            if request.path == "/api/me" { return HTTPResponse(status: 200, body: try Fixture.data("me")) }
            guard calls.next() == 1 else { throw URLError(.notConnectedToInternet) }
            return HTTPResponse(status: 200, body: try Fixture.data("listening-stats"))
        }
        let model = model(net)
        await model.load()
        await model.load()
        #expect(model.summary?.total == 61.5)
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
        #expect(DurationText.short(16260) == "4 h 31 m")
        #expect(DurationText.short(2520) == "42 min")
        #expect(DurationText.short(7200) == "2 h")
    }
}
