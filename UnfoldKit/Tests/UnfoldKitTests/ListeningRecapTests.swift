import Foundation
import Testing
@testable import UnfoldKit

/// What Profile says, and what it leaves out.
@Suite struct ListeningRecapTests {
    private struct Heard {
        let id: String
        var hours: Double
        var length: Double = 10
        var finished: String?
        var touched = "2026-12-20"
        var series: [String] = []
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
                       now: String = "2026-12-31") throws -> ListeningRecap {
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
        return ListeningRecap(stats: stats, progress: progress, books: { _ in nil }, series: { id in books.first { $0.id == id }?.series ?? [] },
                              lastHeard: { lastHeard[$0].map { day($0).date } }, now: day(now).date, timeZone: .gmt)
    }

    @Test func aMarkAloneIsNoBook() throws {
        let recap = try recap([Heard(id: "a", hours: 4, finished: "2026-12-05"), Heard(id: "b", hours: 3.2, finished: "2026-12-06"), Heard(id: "c", hours: 9)], marked: 5)
        // The second was heard for less than a third, and the last isn't finished.
        #expect(recap.books == 1 && recap.onlyMarked == 6)
    }

    @Test func aBookOfUnknownLengthIsNotHeardToTheEnd() throws {
        #expect(try recap([Heard(id: "a", hours: 4, length: 0, finished: "2026-12-05")]).books == 0)
    }

    @Test func eachBookStandsOnceInItsMonthNewestFirst() throws {
        let recap = try recap([Heard(id: "a", hours: 4, finished: "2026-11-05"), Heard(id: "b", hours: 5, finished: "2026-12-06"),
                               Heard(id: "c", hours: 2, touched: "2026-12-20"), Heard(id: "short", hours: 0.1)],
                              days: ["2026-11-01": 3, "2026-11-02": 1, "2026-12-20": 2, "2026-09-01": 1])
        #expect(recap.months.map(\.month.month) == [12, 11, 9])
        #expect(recap.months.map { $0.books.map(\.id) } == [["c", "b"], ["a"], []])
        #expect(recap.months[1].seconds == 4 * 3600 && recap.months[1].days == 2)
        #expect(recap.since == day("2026-09-01") && recap.days == 4)
    }

    /// The server's stamp moves when a book is only touched.
    @Test func whereABookWasHeardLastIsKnownBetterItCounts() throws {
        let recap = try recap([Heard(id: "a", hours: 4, touched: "2026-12-20")], lastHeard: ["a": "2026-10-03"])
        #expect(recap.months.first { !$0.books.isEmpty }?.month.month == 10)
        // Not for a finished one: that has its own day.
        let finished = try self.recap([Heard(id: "a", hours: 4, finished: "2026-11-05")], lastHeard: ["a": "2026-10-03"])
        #expect(finished.months.first { !$0.books.isEmpty }?.month.month == 11)
    }

    @Test func theFactsOfAYear() throws {
        let run = Dictionary(uniqueKeysWithValues: (0..<8).map { (day("2026-10-01").adding($0).key, 1.0 + Double($0) / 10) })
        let recap = try recap([Heard(id: "a", hours: 9, finished: "2026-10-05", series: ["Tides"]), Heard(id: "b", hours: 8, finished: "2026-11-05", series: ["Tides", "Seas"]),
                               Heard(id: "c", hours: 12, length: 20, finished: "2026-12-05"), Heard(id: "d", hours: 30, length: 30, finished: "2025-12-05", series: ["Tides"])],
                              days: run.merging(["2025-12-05": 11]) { a, _ in a })
        #expect(recap.year.year == 2026)
        #expect(recap.year.series == ListeningRecap.Series(name: "Tides", books: 2, seconds: 17 * 3600, last: "b"))
        #expect(recap.year.book?.id == "c" && recap.year.book?.duration == 20 * 3600)
        #expect(recap.year.day?.day == day("2026-10-08"))
        #expect(recap.year.run == Streak(days: 8, end: day("2026-10-08")))
    }

    @Test func aFactThatSaysLittleIsLeftOut() throws {
        let recap = try recap([Heard(id: "a", hours: 9, finished: "2026-12-05", series: ["Tides"]), Heard(id: "b", hours: 8, finished: "2026-12-06", series: ["Seas"])],
                              days: ["2026-12-01": 1, "2026-12-02": 1, "2026-12-04": 1, "2026-12-06": 1, "2026-12-08": 1, "2026-12-10": 1])
        #expect(recap.year.isEmpty)
    }

    /// On the first of January the page is not empty.
    @Test func aYearWithFewBooksFallsBackToTheOneBefore() throws {
        let old = ["a", "b", "c"].map { Heard(id: $0, hours: 9, finished: "2025-06-05") }, days = ["2025-06-05": 9.0, "2026-01-01": 1]
        #expect(try recap(old + [Heard(id: "d", hours: 9, finished: "2026-01-01")], days: days, now: "2026-01-02").year.year == 2025)
        #expect(try recap([], days: days, now: "2026-01-02").year.year == 2026)
    }

    @Test func aNewListenerHasNothing() throws {
        let recap = try recap([], days: [:])
        #expect(recap.books == 0 && recap.days == 0 && recap.since == nil && recap.months.isEmpty && recap.year.isEmpty)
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
        #expect(recap.months.map { [$0.month.month] + $0.books.map(\.id) as [AnyHashable] } == [[12, "c"], [11, "a"], [10, "b"]] as [[AnyHashable]])
    }
}
