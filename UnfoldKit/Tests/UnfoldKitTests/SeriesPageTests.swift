import Foundation
import Testing
@testable import UnfoldKit

private func book(_ id: String, hours: Double, in series: String, size: Int64 = 0) -> BookSummary {
    BookSummary(id: id, title: "Book \(id)", author: "Ada Example", duration: hours * 3600, seriesName: series,
                isPlayable: hours > 0, size: size)
}

private func place(hours: Double, finished: Bool = false) -> MediaProgress {
    MediaProgress(libraryItemId: nil, currentTime: hours * 3600, duration: nil, isFinished: finished)
}

/// The figures on a series' page, worked out by hand.
struct SeriesFiguresTests {
    private func series(_ hours: Double...) -> UnfoldKit.Shelf {
        let books = hours.enumerated().map { book("\($0 + 1)", hours: $1, in: "Lanterns #\($0 + 1)") }
        return Shelves(books: books, names: LibraryNames(), authors: []).series[0]
    }

    @Test func theyAreOfTheWholeSeries() {
        // 10 finished, 2.5 of 8 heard, 6 not begun.
        let sum = series(10, 8, 6).figures(in: ["1": place(hours: 0, finished: true), "2": place(hours: 2.5), "other": place(hours: 50)])
        #expect(sum.finished == 1 && sum.withoutLength == 0)
        #expect(sum.length == 24 * 3600 && sum.listened == 12.5 * 3600 && sum.left == 11.5 * 3600)
    }

    /// Each book's rest at its own speed; what was listened to, and the length, are the books' own.
    @Test func whatIsLeftIsAtTheSpeedOfEachBook() {
        let sum = series(10, 8, 6).figures(in: ["1": place(hours: 4), "2": place(hours: 2)]) { ["1": 1.5, "2": 2][$0] ?? 1 }
        #expect(sum.length == 24 * 3600 && sum.listened == 6 * 3600 && sum.left == (4 + 3 + 6) * 3600)
    }

    @Test func nothingHeardAndEverythingHeard() {
        let shelf = series(10, 8)
        let none = shelf.figures(in: [:])
        #expect(none.finished == 0 && none.listened == 0 && none.left == 18 * 3600)
        // Finished a little before the end, as the server does it: nothing is left all the same.
        let all = shelf.figures(in: ["1": place(hours: 9.9, finished: true), "2": place(hours: 8, finished: true)])
        #expect(all.finished == 2 && all.listened == 18 * 3600 && all.left == 0)
    }

    @Test func aPlacePastTheEndIsTheEnd() {
        #expect(series(10).figures(in: ["1": place(hours: 11)]).left == 0)
    }

    @Test func aBookWithoutALengthIsInNoneOfTheTimes() {
        let sum = series(10, 0, 6).figures(in: ["1": place(hours: 0, finished: true), "2": place(hours: 3, finished: true)])
        #expect(sum.finished == 2 && sum.withoutLength == 1)
        #expect(sum.length == 16 * 3600 && sum.listened == 10 * 3600 && sum.left == 6 * 3600)
        #expect(series(0).figures(in: [:]).length == 0)
    }

    @Test func aPieceForEachBookAsFarAsItWasHeard() {
        let places = ["1": place(hours: 0, finished: true), "2": place(hours: 2), "4": place(hours: 1)]
        #expect(series(10, 8, 6).pieces(in: places) == [
            .init(length: 36_000, heard: 1), .init(length: 28_800, heard: 0.25), .init(length: 21_600, heard: 0),
        ])
        // Of unknown length: as long as the others on average, and full only when it is finished.
        #expect(series(10, 0, 6, 0).pieces(in: ["2": place(hours: 3, finished: true), "4": place(hours: 1)]) == [
            .init(length: 36_000, heard: 0), .init(length: 28_800, heard: 1), .init(length: 21_600, heard: 0), .init(length: 28_800, heard: 0),
        ])
        #expect(series(0, 0).pieces(in: [:]) == [.init(length: 1, heard: 0), .init(length: 1, heard: 0)])
        #expect(series(1).pieces(in: ["1": place(hours: 5)]) == [.init(length: 3600, heard: 1)])
    }

    @Test func thePiecesFillTheLine() {
        func spans(_ hours: Double..., width: CGFloat) -> [CGFloat] {
            UnfoldKit.Shelf.spans(of: hours.map { .init(length: $0, heard: 0) }, width: width).flatMap { [$0.x, $0.width] }
        }
        // 2 for each, and the other 100 by their lengths.
        #expect(spans(10, 30, 60, width: 112) == [0, 12, 15, 32, 50, 62])
        #expect(spans(7, width: 300) == [0, 300])
        #expect(spans(7, width: 0) == [] && spans(width: 300) == [])
        for count in [2, 40, 200, 1000] {
            let many = UnfoldKit.Shelf.spans(of: (0..<count).map { .init(length: Double($0 % 7), heard: 0) }, width: 370)
            #expect(abs(many.last!.x + many.last!.width - 370) < 1e-6 && many.allSatisfy { $0.width > 0 }, "\(count)")
            #expect(zip(many, many.dropFirst()).allSatisfy { $0.x + $0.width < $1.x }, "\(count)")
        }
    }

    @Test func theFactsInOneLine() {
        func facts(_ shelf: UnfoldKit.Shelf, _ finished: String...) -> String {
            shelf.facts(in: Dictionary(uniqueKeysWithValues: finished.map { ($0, place(hours: 1, finished: true)) }))
        }
        #expect(facts(series(10, 8, 6)) == "Ada Example · 3 books · 24 h")
        #expect(facts(series(10, 8, 6), "1", "2") == "Ada Example · 3 books, 2 finished · 24 h")
        #expect(facts(series(10, 8.5), "1", "2") == "Ada Example · 2 books, all finished · 19 h")
        #expect(facts(series(0.75)) == "Ada Example · 1 book · 45 min")
        #expect(facts(series(1)) == "Ada Example · 1 book · 1 h" && facts(series(0), "1") == "Ada Example · 1 book, finished")
        func by(_ authors: String...) -> String {
            let books = authors.enumerated().map { BookSummary(id: "\($0)", title: "", author: $1, duration: 7200, seriesName: "Lanterns #\($0)", isPlayable: true, size: 0) }
            return Shelves(books: books, names: LibraryNames(), authors: []).series[0].facts(in: [:])
        }
        #expect(by("Ada", "Ben", "Ada") == "Ada, Ben · 3 books · 6 h")
        #expect(by("Ada", "Ben", "Cleo") == "Several authors · 3 books · 6 h" && by("", "") == "2 books · 4 h")
    }

    @Test func theLineInWords() {
        let places = ["1": place(hours: 0, finished: true), "2": place(hours: 2.5)]
        #expect(series(10, 8, 6).figures(in: places).spoken(of: 3) == "1 of 3 finished, 12 hours, 30 minutes listened, 11 hours, 30 minutes left")
        #expect(series(0, 0).figures(in: places).spoken(of: 2) == "1 of 2 finished")
    }
}

@MainActor
struct SeriesOfABookTests {
    @Test func aBookIsInNoneInOneOrInTwo() async {
        let server = FakeLibraryAPI()
        let library = LibraryModel(api: server, defaults: UserDefaults(suiteName: "unfold-tests-\(UUID().uuidString)")!)
        let net = FakeTransport { _ in throw URLError(.notConnectedToInternet) }
        let browse = BrowseModel(client: sampleClient(net), library: library)
        #expect(browse.series(of: "1").isEmpty)
        // With no connection, from what is on the device.
        browse.downloaded = [book("0", hours: 1, in: ""), book("1", hours: 1, in: "Lanterns #3"), book("2", hours: 1, in: "Shore, Lanterns #1.5")]
        server.fail("libraries", with: ABSError.offline)
        await library.load()
        await browse.settled()
        func told(_ id: String) -> [String] { browse.series(of: id).map { "\($0.series ?? "")|\($0.number ?? "")" } }
        #expect(told("0").isEmpty && told("gone").isEmpty)
        #expect(told("1") == ["Lanterns|3"])
        // In the order of the server.
        #expect(told("2") == ["Shore|", "Lanterns|1.5"])
        #expect(browse.shelf(UnfoldKit.Shelf.id(.series, "Lanterns"))?.count == 2)
    }
}

@MainActor
struct DownloadTheRestTests {
    private func net(_ refused: String...) -> FakeTransport {
        FakeTransport { request in
            let id = request.url?.lastPathComponent ?? ""
            if refused.contains(id) { return HTTPResponse(status: 500, body: Data()) }
            return HTTPResponse(status: 200, body: Data(#"{"id":"\#(id)","media":{"metadata":{"title":"Book \#(id)"},"duration":3600,"tracks":[{"index":1,"duration":3600,"contentUrl":"/api/items/\#(id)/file/1"}]}}"#.utf8))
        }
    }

    @Test func onlyWhatIsNotHereAndNotOnItsWayIsAskedFor() async throws {
        let store = tempStore(), fetcher = FakeFileFetcher(), client = sampleClient(net())
        try putDownloaded(try await client.book("1"), in: store)
        let model = DownloadsModel(store: store, fetcher: fetcher)
        await model.download(try await client.book("2"), client: client)
        #expect(["1", "2", "3", "4"].map(model.canAsk) == [false, false, true, true])
        try await model.download(["1", "2", "3", "4"], client: client)
        #expect(await fetcher.started.map(\.bookID) == ["2", "3", "4"])
        #expect(!model.canAsk(for: "4"))
    }

    @Test func aBookTheServerFailsOnDoesNotHoldUpTheOthers() async throws {
        let fetcher = FakeFileFetcher(), model = DownloadsModel(store: tempStore(), fetcher: fetcher)
        await #expect(throws: ABSError.server(500)) { try await model.download(["1", "2", "3"], client: sampleClient(net("1"))) }
        #expect(await fetcher.started.map(\.bookID) == ["2", "3"])
        #expect(model.canAsk(for: "1"))
    }

    @Test func withNoConnectionItStopsAtOnce() async {
        let net = FakeTransport { _ in throw URLError(.notConnectedToInternet) }
        let model = DownloadsModel(store: tempStore(), fetcher: FakeFileFetcher())
        await #expect(throws: ABSError.offline) { try await model.download(["1", "2"], client: sampleClient(net)) }
        #expect(net.requests.count == 1)
    }

    @Test func theRoomIsWhatTheServerSaysOrTheUsual() async throws {
        #expect(DownloadsModel.room(for: [book("1", hours: 1, in: "", size: 5_000_000), book("2", hours: 1, in: "")]) == 5_000_000 + 57_600_000)
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("items-page-0")) }
        #expect(try await sampleClient(net).items(in: "lib", page: 0, limit: 1).books.map(\.size) == [380_432])
    }
}

private func sampleClient(_ net: FakeTransport) -> ABSClient {
    ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net), transport: net)
}
