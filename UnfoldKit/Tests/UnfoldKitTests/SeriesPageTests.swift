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

    @Test func theCoversStandAroundTheBookTheListenerIsAt() {
        let shelf = series(1, 1, 1, 1, 1, 1, 1)
        func around(_ id: String?) -> String { shelf.around(id, most: 5).map(\.id).joined() }
        #expect(around("1") == "12345" && around("4") == "23456" && around("7") == "34567" && around(nil) == "12345")
        #expect(series(1, 1).around("2", most: 5).map(\.id) == ["1", "2"])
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
