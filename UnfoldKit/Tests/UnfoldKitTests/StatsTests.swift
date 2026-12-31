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
