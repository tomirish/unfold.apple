import Foundation
import Testing
@testable import UnfoldKit

struct BookTimelineTests {
    let timeline = BookTimeline(tracks: [AudioTrack(index: 1, duration: 50), AudioTrack(index: 2, duration: 60),
                                         AudioTrack(index: 3, duration: 70)])

    @Test func zeroIsStartOfFirstTrack() {
        #expect(timeline.locate(0) == TrackPosition(track: 0, offset: 0))
    }

    @Test func timeInsideSecondTrack() {
        #expect(timeline.locate(61.5) == TrackPosition(track: 1, offset: 11.5))
        #expect(timeline.locate(50) == TrackPosition(track: 1, offset: 0))
    }

    @Test func endOfBookIsEndOfLastTrack() {
        #expect(timeline.locate(180) == TrackPosition(track: 2, offset: 70))
    }

    @Test func clampsBeforeStartAndAfterEnd() {
        #expect(timeline.locate(-5) == TrackPosition(track: 0, offset: 0))
        #expect(timeline.locate(999) == TrackPosition(track: 2, offset: 70))
    }

    @Test(arguments: [0.0, 12.5, 50, 77.25, 110, 179.9])
    func roundTrips(time: Double) {
        #expect(abs(timeline.bookTime(of: timeline.locate(time)) - time) < 0.0001)
    }

    @Test func anEmptyBookStaysAtZero() {
        #expect(BookTimeline(tracks: []).locate(10) == TrackPosition(track: 0, offset: 0))
    }
}

struct DurationTextTests {
    @Test func lengths() {
        #expect(DurationText.length(16 * 3600 + 10 * 60) == "16 h 10 min")
        #expect(DurationText.length(45 * 60) == "45 min")
        #expect(DurationText.length(20) == "1 min")
        #expect(DurationText.length(0) == "0 min")
    }

    @Test func timeLeft() {
        let started = MediaProgress(libraryItemId: "b", currentTime: 3600, duration: 4 * 3600 + 12 * 60, isFinished: false)
        #expect(DurationText.left(duration: 4 * 3600 + 12 * 60, progress: started) == "3 h 12 min left")
        let done = MediaProgress(libraryItemId: "b", currentTime: 100, duration: 100, isFinished: true)
        #expect(DurationText.left(duration: 100, progress: done) == "Finished")
        #expect(DurationText.left(duration: 45 * 60, progress: nil) == "45 min")
    }

    @Test func clock() {
        #expect(DurationText.clock(12 * 3600 + 58 * 60 + 3) == "12:58:03")
        #expect(DurationText.clock(245) == "4:05")
    }
}

final class FakeLibraryAPI: LibraryAPI, @unchecked Sendable {
    let books = [
        BookSummary(id: "1", title: "A Wizard of Earthsea", author: "Ursula K. Le Guin", duration: 25000, addedAt: 100),
        BookSummary(id: "2", title: "Dune", author: "Frank Herbert", duration: 75000, addedAt: 200),
        BookSummary(id: "3", title: "Emma", author: "Jane Austen", duration: 60000, addedAt: 300),
    ]

    func libraries() async throws -> [Library] {
        [Library(id: "a", name: "Audiobooks", mediaType: "book"), Library(id: "b", name: "Kids", mediaType: "book")]
    }
    func allBooks(in libraryID: String, pageSize: Int) async throws -> [BookSummary] { libraryID == "a" ? books : [] }
    func itemsInProgress() async throws -> [BookSummary] { [books[1], BookSummary(id: "other", title: "Elsewhere", author: "", duration: 1)] }
    func progress() async throws -> [String: MediaProgress] {
        ["2": MediaProgress(libraryItemId: "2", currentTime: 75000 - 600, duration: 75000, isFinished: false)]
    }
}

@MainActor
struct LibraryModelTests {
    private func defaults() -> UserDefaults {
        let name = "unfold-tests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    @Test func searchMatchesTitleOrAuthorIgnoringCase() async {
        let model = LibraryModel(api: FakeLibraryAPI(), defaults: defaults())
        await model.load()
        model.search = "dune"
        #expect(model.shown.map(\.id) == ["2"])
        model.search = "AUSTEN"
        #expect(model.shown.map(\.id) == ["3"])
        model.search = " "
        #expect(model.shown.count == 3)
    }

    @Test func continueListeningKeepsThisLibraryOnly() async {
        let model = LibraryModel(api: FakeLibraryAPI(), defaults: defaults())
        await model.load()
        #expect(model.continueListening.map(\.id) == ["2"])
        #expect(model.leftText(for: model.books[1]) == "10 min left")
        #expect(model.leftText(for: model.books[0]) == "6 h 57 min")
    }

    @Test func remembersTheChosenLibrary() async {
        let store = defaults()
        let first = LibraryModel(api: FakeLibraryAPI(), defaults: store)
        await first.load()
        #expect(first.current?.id == "a")
        await first.choose(Library(id: "b", name: "Kids", mediaType: "book"))
        let second = LibraryModel(api: FakeLibraryAPI(), defaults: store)
        await second.load()
        #expect(second.current?.id == "b")
        #expect(second.books.isEmpty)
    }
}

@MainActor
struct SignInModelTests {
    @Test func signInDisabledUntilAllFieldsFilled() {
        let model = SignInModel(transport: FakeTransport { _ in HTTPResponse(status: 500, body: Data()) })
        #expect(!model.canSignIn)
        model.address = "books.example.com"
        model.username = "demo"
        #expect(!model.canSignIn)
        model.password = "pw"
        #expect(model.canSignIn)
    }

    @Test func signsInAgainstTheRecordedServer() async {
        let model = SignInModel(transport: FakeTransport.routes(["/status": (200, "status"), "/login": (200, "login")]))
        model.address = "books.example.com"
        model.username = "demo"
        model.password = "pw"
        let credentials = await model.signIn()
        #expect(credentials?.accessToken == "test-access-token")
        #expect(model.password.isEmpty)
    }

    @Test func checksTheServerAsItIsTyped() async {
        let model = SignInModel(transport: FakeTransport.routes(["/status": (200, "status")]))
        await model.checkServer()
        #expect(model.serverCheck == .none)
        model.address = "books.example.com"
        await model.checkServer()
        #expect(model.serverCheck == .ready("2.39.0"))
        model.address = "http://books.example.com"
        await model.checkServer()
        #expect(model.serverCheck == .problem("Unfold needs an https address."))
    }

    @Test func saysWhenTheServerIsntAudiobookshelfOrCantBeReached() async {
        let notABS = SignInModel(transport: FakeTransport { _ in HTTPResponse(status: 404, body: Data()) })
        notABS.address = "example.com"
        await notABS.checkServer()
        #expect(notABS.serverCheck == .problem("That isn't an Audiobookshelf server."))
        let away = SignInModel(transport: FakeTransport { _ in throw ABSError.offline })
        away.address = "books.example.com"
        await away.checkServer()
        #expect(away.serverCheck == .problem("Can't reach this server."))
    }

    @Test func showsPlainWordsForEachError() async {
        let model = SignInModel(transport: FakeTransport.routes(["/status": (200, "status"), "/login": (401, "")]))
        model.address = "books.example.com"
        model.username = "demo"
        model.password = "wrong"
        _ = await model.signIn()
        #expect(model.state == .failed("Wrong username or password."))
        model.address = "http://books.example.com"
        _ = await model.signIn()
        #expect(model.state == .failed("Unfold needs an https address."))
        #expect(SignInModel.message(for: ABSError.serverTooOld("2.19.4")) == "This server runs Audiobookshelf 2.19.4. Unfold needs 2.26.0 or later.")
    }

}

struct FixtureHygieneTests {
    /// The fixtures come from a throwaway local server; nothing private may ride along.
    @Test func fixturesHoldNothingPrivate() throws {
        let names = Fixture.names()
        #expect(names.count >= 16)
        let ipv4 = try Regex(#"\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b"#)
        for name in names {
            let text = String(decoding: try Fixture.data(name), as: UTF8.self)
            #expect(!text.contains("eyJ"), "\(name) holds a JWT")
            #expect(!text.contains("/home/") && !text.contains("/Users/"), "\(name) holds a local path")
            for match in text.matches(of: ipv4) {
                #expect(text[match.range] == "127.0.0.1", "\(name) holds an address other than 127.0.0.1")
            }
        }
    }
}
