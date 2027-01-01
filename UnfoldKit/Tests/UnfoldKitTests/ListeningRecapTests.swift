import Foundation
import Testing
@testable import UnfoldKit

/// What Profile and the facts of Listening Stats say, and what they leave out.
@Suite struct ListeningRecapTests {
    private struct Heard {
        let id: String
        var hours: Double
        var length: Double = 10
        var finished: String?
        var touched = "2026-12-20"
        var series: String?
    }

    private struct Places: LibraryAPI {
        func libraries() async throws -> [Library] { [Library(id: "l", name: "Audiobooks", mediaType: "book")] }
        func allBooks(in libraryID: String, pageSize: Int) async throws -> [BookSummary] { [] }
        func itemsInProgress() async throws -> [BookSummary] { [] }
        func progress() async throws -> [String: MediaProgress] {
            Dictionary(uniqueKeysWithValues: ["a", "b", "c"].map {
                ($0, MediaProgress(libraryItemId: $0, currentTime: 500, duration: 36_000, isFinished: false, lastUpdate: at("2026-12-20")))
            })
        }
    }

    private static func at(_ key: String) -> Double { day(key).date.timeIntervalSince1970 * 1000 }

    /// `days` in hours; `marked` are finished with nothing heard.
    private func recap(_ books: [Heard], days: [String: Double] = ["2026-12-20": 1], marked: Int = 0, lastHeard: [String: String] = [:],
                       hasLibrary: Bool = true, now: String = "2026-12-31") throws -> ListeningRecap {
        let items = books.map { #""\#($0.id)":{"id":"\#($0.id)","timeListening":\#($0.hours * 3600),"mediaMetadata":{"title":"Book \#($0.id)","authors":[]}}"# }
        let heard = days.map { #""\#($0.key)":\#($0.value * 3600)"# }
        let stats = try JSONDecoder().decode(ListeningStats.self, from: Data(#"""
        {"totalTime":\#(days.values.reduce(0, +) * 3600),"days":{\#(heard.joined(separator: ","))},"items":{\#(items.joined(separator: ","))}}
        """#.utf8))
        var progress: [String: MediaProgress] = [:]
        for book in books {
            progress[book.id] = MediaProgress(libraryItemId: book.id, currentTime: 60, duration: book.length * 3600, isFinished: book.finished != nil,
                                              lastUpdate: Self.at(book.touched), finishedAt: book.finished.map(Self.at))
        }
        for i in 0..<marked { progress["m\(i)"] = MediaProgress(libraryItemId: "m\(i)", currentTime: 0, duration: 3600, isFinished: true, finishedAt: Self.at("2026-07-04")) }
        return ListeningRecap(stats: stats, progress: progress, books: { id in
                                  books.first { hasLibrary && $0.id == id }.map { BookSummary(id: id, title: "Book \(id)", author: "", duration: $0.length * 3600) }
                              }, series: { id in books.first { hasLibrary && $0.id == id }?.series },
                              lastHeard: { lastHeard[$0].map { day($0).date } }, now: day(now).date, timeZone: .gmt)
    }

    /// Years of old books are marked by hand: they count, and are neither listening nor a fact.
    @Test func aMarkAloneIsABookAndNoListening() throws {
        let heard = ["a", "b", "c"].map { Heard(id: $0, hours: 4, finished: "2026-06-05") }
        let recap = try recap(heard + [Heard(id: "third", hours: 3.2, length: 90, finished: "2026-12-06"), Heard(id: "now", hours: 9)], marked: 50)
        #expect(recap.since == day("2026-12-20") && recap.days == 1)
        #expect(recap.finished.count == 54 && recap.finished.first?.id == "third" && recap.finished.first?.day == day("2026-12-06"))
        #expect(recap.finished.last?.title == "Book a" && !recap.finished.contains { $0.id == "now" })
        #expect(recap.recent.map(\.id) == ["now", "third", "c", "b", "a"])
        #expect(recap.years[2026]?.book?.duration == 36_000)
    }

    /// One that is only marked and not in this library has no name here, and none is made up.
    @Test func aFinishedBookOfAnotherLibraryHasNoMadeUpTitle() throws {
        let recap = try recap([Heard(id: "a", hours: 4, finished: "2026-12-05")], marked: 1, hasLibrary: false)
        #expect(recap.finished.map(\.title) == ["Book a", nil])
    }

    @Test func aBookOfUnknownLengthIsNoFact() throws {
        let books = ["a", "b", "c"].map { Heard(id: $0, hours: 4, length: 0, finished: "2026-12-05") }
        let recap = try recap(books)
        #expect(recap.finished.count == 3 && recap.years[2026]?.book == nil)
    }

    @Test func recentBooksGoByWhenTheyWereHeard() throws {
        // Marked in one evening, and heard months apart.
        let books = [Heard(id: "a", hours: 4, finished: "2026-12-20"), Heard(id: "b", hours: 5, finished: "2026-12-20"), Heard(id: "c", hours: 6, touched: "2026-11-20"),
                     Heard(id: "short", hours: 0.1, touched: "2026-07-01")]
        #expect(try recap(books, lastHeard: ["a": "2026-08-01", "b": "2026-10-01"]).recent.map(\.id) == ["c", "b", "a"])
        // The one they are in is there from its first minute, one that was only finished is not.
        #expect(try recap(books, lastHeard: ["a": "2026-08-01", "b": "2026-10-01", "short": "2026-12-30"]).recent.map(\.id) == ["short", "c", "b", "a"])
        #expect(try recap([Heard(id: "short", hours: 0.1, finished: "2026-12-30")]).recent.isEmpty)
        #expect(try recap((0..<30).map { Heard(id: "\($0)", hours: 1) }).recent.count == 20)
    }

    @Test func theFactsOfAYear() throws {
        let run = Dictionary(uniqueKeysWithValues: (0..<8).map { (day("2026-10-01").adding($0).key, 1.0 + Double($0) / 10) })
        let recap = try recap([Heard(id: "a", hours: 9, finished: "2026-10-05", series: "Tides"), Heard(id: "b", hours: 8, finished: "2026-11-05", series: "Tides"),
                               Heard(id: "c", hours: 12, length: 20, finished: "2026-12-05"), Heard(id: "d", hours: 30, length: 30, finished: "2025-12-05", series: "Tides")],
                              days: run.merging(["2025-12-05": 11]) { a, _ in a })
        let year = try #require(recap.years[2026])
        #expect(year.series == ListeningRecap.Series(name: "Tides", books: 2, seconds: 17 * 3600, lastID: "b"))
        #expect(year.book?.id == "c" && year.book?.duration == 20 * 3600)
        #expect(year.day?.day == day("2026-10-08"))
        #expect(year.run == Streak(days: 8, end: day("2026-10-08")))
        #expect(recap.years[2025]?.isEmpty == true && recap.years.count == 2)
        // All of them together, each book with its whole length.
        #expect(recap.ever.series == ListeningRecap.Series(name: "Tides", books: 3, seconds: 50 * 3600, lastID: "b") && recap.ever.book?.id == "d")
        #expect(recap.ever.day == DayTotal(day: day("2025-12-05"), seconds: 11 * 3600) && recap.ever.run == year.run)
    }

    /// Ten years of old books are only marked: they make the records of all time and none of a year.
    @Test func aBookOnlyMarkedCountsForAllTimeAlone() throws {
        let heard = ["a", "b", "c"].map { Heard(id: $0, hours: 9, finished: "2026-10-05", series: $0 == "c" ? nil : "Tides") }
        let old = [Heard(id: "old", hours: 0, length: 40, finished: "2026-12-30", series: "Seas"), Heard(id: "older", hours: 0, length: 30, finished: "2026-12-30", series: "Seas"),
                   Heard(id: "now", hours: 9, length: 90, series: "Seas")]
        let all = try recap(heard + old)
        #expect(all.years[2026]?.series?.name == "Tides" && all.years[2026]?.book?.duration == 36_000)
        #expect(all.ever.series == ListeningRecap.Series(name: "Seas", books: 2, seconds: 70 * 3600, lastID: "older") && all.ever.book?.id == "old")
        // Without the library nobody knows them all: no record is better than a wrong one.
        let none = try recap(heard + old, hasLibrary: false)
        #expect(none.ever.series == nil && none.ever.book == nil && none.years[2026]?.series == nil)
    }

    /// The longest one, and of two as long the one of more books.
    @Test func theLongestSeriesIsTheOneWithTheMostHours() throws {
        func series(_ name: String, _ lengths: [Double]) -> [Heard] {
            lengths.enumerated().map { Heard(id: "\(name)\($0)", hours: $1, length: $1, finished: "2026-12-05", series: name) }
        }
        let short = series("Short", [5, 5, 5, 5])
        #expect(try recap(short + series("Long", [20, 15])).ever.series?.name == "Long")
        #expect(try recap(short + series("Long", [12, 8])).years[2026]?.series?.name == "Short")
    }

    /// A run over New Year is whole for all time, and each year has its own days of it.
    @Test func newYearsDay() throws {
        let days = Dictionary(uniqueKeysWithValues: (0..<13).map { (day("2026-12-20").adding($0).key, 1.0 + Double($0)) })
        let recap = try recap([], days: days, now: "2027-01-01")
        #expect(recap.ever.run == Streak(days: 13, end: day("2027-01-01")) && recap.ever.day?.day == day("2027-01-01"))
        #expect(recap.years[2026]?.run == Streak(days: 12, end: day("2026-12-31")) && recap.years[2026]?.day?.day == day("2026-12-31"))
        #expect(recap.years[2027]?.isEmpty == true)
    }

    @Test func aFactThatSaysLittleIsLeftOut() throws {
        let recap = try recap([Heard(id: "a", hours: 9, finished: "2026-12-05", series: "Tides"), Heard(id: "b", hours: 8, finished: "2026-12-06", series: "Seas")],
                              days: ["2026-12-01": 1, "2026-12-02": 1, "2026-12-04": 1, "2026-12-06": 1, "2026-12-08": 1, "2026-12-10": 1])
        #expect(recap.years[2026]?.isEmpty == true)
    }

    @Test func aNewListenerHasNothing() throws {
        let recap = try recap([], days: [:])
        #expect(recap.finished.isEmpty && recap.recent.isEmpty && recap.days == 0 && recap.since == nil && recap.years.isEmpty)
    }

    /// The server files the listening by its own clock, and that may be on another day than the listener's.
    @Test(arguments: [(["2026-12-24": 600.0, "2026-12-23": 60], 600.0, "2026-12-24"), (["2026-12-23": 60], 0, "2026-12-24"),
                      (["2026-12-22": 600, "2026-12-21": 60], 600, "2026-12-22"), (["2026-12-22": 600], nil, "2026-12-23"),
                      (["2026-12-24": 600], nil, "2026-12-24")] as [([String: Double], Double?, String)])
    func whichDayItIsOnTheServer(days: [String: Double], today: Double?, is expected: String) throws {
        var body: [String: Any] = ["days": days]
        body["today"] = today
        let stats = try JSONDecoder().decode(ListeningStats.self, from: JSONSerialization.data(withJSONObject: body))
        #expect(ListeningRecap.serverToday(stats, listenersToday: day("2026-12-23")) == day(expected))
    }

    /// From the answers: the last sessions of any device, then where this one stopped if that is the place still, then the stamp.
    @MainActor @Test func lastHeardIsTheBestThereIs() async throws {
        let net = FakeTransport { request in
            guard request.url?.path() == "/api/me/listening-stats" else { return HTTPResponse(status: 404, body: Data()) }
            let items = ["a", "b", "c"].map { #""\#($0)":{"id":"\#($0)","timeListening":7200,"mediaMetadata":{"title":"Book","authors":[]}}"# }.joined(separator: ",")
            let last = #"{"id":"s","timeListening":5,"libraryItemId":"a","updatedAt":\#(Int(Self.at("2026-11-03")))}"#
            return HTTPResponse(status: 200, body: Data(#"{"totalTime":21600,"days":{},"items":{\#(items)},"recentSessions":[\#(last)]}"#.utf8))
        }
        let client = ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net), transport: net)
        let library = LibraryModel(api: Places(), defaults: UserDefaults(suiteName: "recap-\(UUID().uuidString)")!)
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "recap \(UUID().uuidString)"))
        store.claim(for: "me")
        store.listening.noteStop(HeardStop(place: 501, at: day("2026-10-02").date), in: "b")
        // Somebody went on elsewhere since.
        store.listening.noteStop(HeardStop(place: 90, at: day("2026-09-02").date), in: "c")
        let model = StatsModel(api: client, timeZone: .gmt, now: { day("2026-12-31").date })
        #expect(model.recap(library: library, browse: nil, store: store) == nil)
        await library.load()
        await model.load()
        let recap = try #require(model.recap(library: library, browse: nil, store: store))
        #expect(recap.recent.map(\.id) == ["c", "a", "b"])
    }
}
