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
        #expect(DurationText.length(16 * 3600 + 10 * 60) == hard("16 h 10 min"))
        #expect(DurationText.length(45 * 60) == hard("45 min"))
        #expect(DurationText.length(20) == hard("1 min"))
        // At its very end nothing is left, and "0 min left" would say nothing.
        #expect(DurationText.left(duration: 3600, place: 3600, speed: 1) == "Finished" && DurationText.heardAndLeft(duration: 3600, place: 3600, speed: 1) == "100%")
        #expect(DurationText.heardAndLeft(duration: 3600, place: 3599.5, speed: 1) == hard("99% · 1 min left"))
        #expect(DurationText.length(0) == hard("0 min"))
    }

    @Test func timeLeft() {
        let started = MediaProgress(libraryItemId: "b", currentTime: 3600, duration: 4 * 3600 + 12 * 60, isFinished: false)
        #expect(DurationText.left(duration: 4 * 3600 + 12 * 60, progress: started, speed: 1) == hard("3 h 12 min left"))
        let done = MediaProgress(libraryItemId: "b", currentTime: 100, duration: 100, isFinished: true)
        #expect(DurationText.left(duration: 100, progress: done, speed: 1) == "Finished")
        #expect(DurationText.left(duration: 45 * 60, progress: nil, speed: 1) == hard("45 min"))
    }

    /// Nobody knows how much of it is left, and it is not over.
    @Test func aBookWithoutALengthIsNotFinished() {
        func at(_ place: Double, finished: Bool = false) -> MediaProgress { MediaProgress(libraryItemId: "b", currentTime: place, duration: 0, isFinished: finished) }
        #expect(DurationText.left(duration: 0, progress: at(60), speed: 1) == "In Progress" && DurationText.left(duration: 0, progress: at(60, finished: true), speed: 1) == "Finished")
        #expect(DurationText.heardAndLeft(duration: 0, place: 60, speed: 1) == "In Progress")
        #expect(DurationText.lengthAndLeft(duration: 0, progress: at(60), speed: 1) == "In Progress")
    }

    @Test func theButtonSaysWhatItDoes() {
        func word(_ place: Double, finished: Bool = false) -> String {
            MediaProgress?.some(MediaProgress(libraryItemId: "b", currentTime: place, duration: 100, isFinished: finished)).playWord
        }
        #expect(MediaProgress?.none.playWord == "Play" && word(0) == "Play" && word(10) == "Resume" && word(100, finished: true) == "Listen Again")
    }

    @Test func aBookUpNextSaysWhoAndHowLong() {
        #expect(UpNextBook(id: "a", title: "A", author: "Ana Example", duration: 3600).line(left: "30 min left") == "Ana Example · 30 min left")
        #expect(UpNextBook(id: "a", title: "A", author: "", duration: 3600).line(left: "1 h 0 min") == "1 h 0 min")
        #expect(UpNextBook(id: "a", title: "A", author: "Ana Example", duration: 0).line(left: "0 min") == "Ana Example")
    }

    /// The same book said 10 h 33 min in one place and 7 h 2 min in another.
    @Test func timeLeftIsAtTheBooksSpeed() {
        let started = MediaProgress(libraryItemId: "b", currentTime: 3600, duration: 4 * 3600, isFinished: false)
        #expect(DurationText.left(duration: 4 * 3600, progress: started, speed: 1.5) == hard("2 h left"))
        // A length stays a length.
        #expect(DurationText.left(duration: 4 * 3600, progress: nil, speed: 1.5) == hard("4 h"))
        // As the players have it.
        #expect(DurationText.heardAndLeft(duration: 4 * 3600, place: 3600, speed: 1.5) == hard("25% · 2 h left"))
        #expect(DurationText.heardAndLeft(duration: 4 * 3600, place: 0, speed: 1.5) == hard("4 h"))
    }

    @Test func aPageSaysTheLengthOfABookNotBegunOnce() {
        func line(_ progress: MediaProgress?) -> String { DurationText.lengthAndLeft(duration: 13 * 3600, progress: progress, speed: 2) }
        func at(_ time: Double, finished: Bool = false) -> MediaProgress {
            MediaProgress(libraryItemId: "b", currentTime: time, duration: 13 * 3600, isFinished: finished)
        }
        #expect(line(nil) == hard("13 h") && line(at(0)) == hard("13 h"))
        #expect(line(at(3600)) == hard("13 h · 6 h left") && line(at(0, finished: true)) == hard("13 h · Finished"))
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

    private let lock = NSLock()
    private var failing: [String: any Error] = [:]
    private var place = MediaProgress(libraryItemId: "2", currentTime: 75000 - 600, duration: 75000, isFinished: false, lastUpdate: 1000)

    /// The server's place in Dune.
    func setPlace(_ time: Double, at lastUpdate: Double) {
        lock.withLock {
            place = MediaProgress(libraryItemId: "2", currentTime: time, duration: 75000, isFinished: false, lastUpdate: lastUpdate)
        }
    }

    /// Makes one call ("libraries", "books", "started", "progress") fail until set back to nil.
    func fail(_ call: String, with error: (any Error)?) { lock.withLock { failing[call] = error } }
    private func check(_ call: String) throws { if let error = lock.withLock({ failing[call] }) { throw error } }

    func libraries() async throws -> [Library] {
        try check("libraries")
        return [Library(id: "a", name: "Audiobooks", mediaType: "book"), Library(id: "b", name: "Kids", mediaType: "book")]
    }
    /// The slow library's books come only after this long.
    var delays: [String: Duration] = [:]
    private var asked: [String] = []
    var librariesAsked: [String] { lock.withLock { asked } }
    func allBooks(in libraryID: String, pageSize: Int) async throws -> [BookSummary] {
        lock.withLock { asked.append(libraryID) }
        if let delay = delays[libraryID] { try await Task.sleep(for: delay) }
        try check("books")
        return libraryID == "a" ? books : [BookSummary(id: "kids", title: "Three Parts", author: "Ben Example", duration: 60)]
    }
    func itemsInProgress() async throws -> [BookSummary] {
        try check("started")
        return [books[1], BookSummary(id: "other", title: "Elsewhere", author: "", duration: 1)]
    }
    func progress() async throws -> [String: MediaProgress] {
        try check("progress")
        return ["2": lock.withLock { place }]
    }
}

@MainActor
struct LibraryModelTests {
    private func defaults() -> UserDefaults { MemoryDefaults() }

    @Test func searchMatchesTitleOrAuthorIgnoringCase() async {
        let model = LibraryModel(api: FakeLibraryAPI(), defaults: defaults())
        await model.load()
        model.search = "dune"
        #expect(model.shown.map(\.id) == ["2"])
        model.search = "AUSTEN"
        #expect(model.shown.map(\.id) == ["3"])
        model.search = " "
        #expect(model.shown.count == 3)
        model.search = "emma"
        #expect(model.matching([model.books[0], model.books[2]]).map(\.id) == ["3"])
    }

    /// Search is a tab of its own: what is typed there leaves the library as it is.
    @Test func aSearchOfItsOwnLeavesTheLibraryAlone() async {
        let model = LibraryModel(api: FakeLibraryAPI(), defaults: defaults())
        await model.load()
        #expect(model.matching(model.books, "dune").map(\.id) == ["2"])
        #expect(model.shown.count == 3)
    }

    @Test func continueListeningKeepsThisLibraryOnly() async {
        let model = LibraryModel(api: FakeLibraryAPI(), defaults: defaults())
        await model.load()
        #expect(model.continueListening.map(\.id) == ["2"])
        #expect(model.leftText(for: model.books[1]) == hard("10 min left"))
        #expect(model.leftText(for: model.books[0]) == hard("6 h 57 min"))
        // What has no audio has no time, not "0 min".
        let paper = BookSummary(id: "p", title: "Paper", author: "", duration: 0, isPlayable: false, isPDF: true)
        #expect(model.leftText(for: paper) == "PDF")
        model.note(MediaProgress(libraryItemId: "p", currentTime: 0, duration: 0, isFinished: true))
        #expect(model.leftText(for: paper) == "Finished")
        #expect(model.leftText(for: BookSummary(id: "e", title: "Empty", author: "", duration: 0, isPlayable: false)) == "No audio on your server")
    }

    /// A speed set in the player counts at once, and one kept from before from the start.
    @Test func timeLeftFollowsTheSpeedKeptForTheBook() async {
        let kept = defaults()
        BookSpeeds(defaults: kept).set(2, for: "2")
        let model = LibraryModel(api: FakeLibraryAPI(), defaults: kept)
        await model.load()
        #expect(model.leftText(for: model.books[1]) == hard("5 min left"))
        let player = PlayerRig(defaults: kept).player()
        player.onSpeed = { model.readSpeeds() }
        await player.play("2")
        player.setSpeed(1.25)
        #expect(model.leftText(for: model.books[1]) == hard("8 min left") && model.speed(of: "1") == 1)
    }

    private func place(_ time: Double, in id: String, at lastUpdate: Double, finished: Bool = false) -> MediaProgress {
        MediaProgress(libraryItemId: id, currentTime: time, duration: 25000, isFinished: finished, lastUpdate: lastUpdate)
    }

    /// After listening, the library still showed where the book had been before.
    @Test func whatWasJustHeardShowsAtOnce() async {
        let model = LibraryModel(api: FakeLibraryAPI(), defaults: defaults())
        await model.load()
        model.placeHere = { [self] id in id == "1" ? place(7000, in: "1", at: 5000) : nil }
        model.note(place(7000, in: "1", at: 5000))
        #expect(model.continueListening.map(\.id) == ["1", "2"])
        #expect(model.leftText(for: model.books[0]) == hard("5 h left"))
        // The server does not have it yet.
        await model.load()
        #expect(model.continueListening.map(\.id) == ["1", "2"] && model.progress["1"]?.currentTime == 7000)
        model.note(place(25000, in: "1", at: 6000, finished: true))
        #expect(model.continueListening.map(\.id) == ["2"])
        #expect(model.leftText(for: model.books[0]) == "Finished")
    }

    @Test func aNewerPlaceFromAnotherDeviceWins() async {
        let api = FakeLibraryAPI()
        let model = LibraryModel(api: api, defaults: defaults())
        await model.load()
        var here = place(100, in: "2", at: 9_000_000)
        model.placeHere = { $0 == "2" ? here : nil }
        // This device's clock is hours ahead.
        model.note(here)
        await model.refreshPlaces()
        #expect(model.progress["2"]?.currentTime == 100)
        api.setPlace(900, at: 6000)
        here = place(900, in: "2", at: 6000)
        await model.refreshPlaces()
        #expect(model.progress["2"]?.currentTime == 900)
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
        #expect(second.books.map(\.id) == ["kids"])
    }

    @Test func theBooksShowEvenWhenPlacesDoNotLoad() async {
        let api = FakeLibraryAPI()
        api.fail("progress", with: ABSError.server(500))
        api.fail("started", with: ABSError.server(500))
        let model = LibraryModel(api: api, defaults: defaults())
        var noted = 0
        model.onProgress = { _ in noted += 1 }
        await model.load()
        #expect(model.books.count == 3)
        #expect(model.error == nil)
        #expect(noted == 0)
        api.fail("progress", with: nil)
        api.fail("started", with: nil)
        await model.load()
        #expect(model.progress["2"]?.currentTime == 74400)
        #expect(noted == 1)
        // A later failure keeps the places already known.
        api.fail("progress", with: ABSError.server(500))
        api.fail("started", with: ABSError.server(500))
        await model.load()
        #expect(model.progress["2"]?.currentTime == 74400)
        #expect(model.continueListening.map(\.id) == ["2"])
    }

    @Test(arguments: [ABSError.offline, .server(502), .untrustedCertificate, .notAudiobookshelf, .signedOut])
    func anyFailureToLoadLeavesRoomForTheDownloads(error: ABSError) async {
        let api = FakeLibraryAPI()
        let model = LibraryModel(api: api, defaults: defaults())
        #expect(!model.couldNotLoad)
        api.fail("libraries", with: error)
        await model.load()
        #expect(model.couldNotLoad)
        api.fail("libraries", with: nil)
        await model.load()
        #expect(!model.couldNotLoad)
    }

    /// The slower answer came last, and put its books under the other library's name.
    @Test func theLibraryChosenLastIsTheOneShown() async {
        let api = FakeLibraryAPI()
        let model = LibraryModel(api: api, defaults: defaults())
        await model.load()
        api.delays = ["a": .milliseconds(100)]
        async let slow: Void = model.choose(model.libraries[0])
        while api.librariesAsked.count < 2 { await Task.yield() }
        await model.choose(model.libraries[1])
        await slow
        #expect(model.current?.id == "b")
        #expect(model.books.map(\.id) == ["kids"])
        #expect(!model.isLoading)
    }

    @Test func anotherLibraryNeverShowsTheFirstOnesBooks() async {
        let api = FakeLibraryAPI()
        let model = LibraryModel(api: api, defaults: defaults())
        await model.load()
        api.fail("books", with: ABSError.offline)
        await model.choose(model.libraries[1])
        #expect(model.books.isEmpty && model.continueListening.isEmpty && model.error == .offline)
        api.fail("books", with: nil)
        await model.choose(model.libraries[1])
        #expect(model.books.map(\.id) == ["kids"] && model.error == nil)
    }

    @Test func aListIsLoadedAgainOnceItIsOld() async {
        let api = FakeLibraryAPI()
        let model = LibraryModel(api: api, defaults: defaults())
        for _ in 0..<3 { await model.load(ifOlderThan: 300) }
        #expect(api.librariesAsked.count == 1)
        await model.load(ifOlderThan: 300, now: Date() + 301)
        #expect(api.librariesAsked.count == 2)
    }

    /// The car asks on every tap of a tab. With the last load failed the books it has are no answer.
    @Test func aListIsLoadedAgainAfterALoadThatFailed() async {
        let api = FakeLibraryAPI()
        let model = LibraryModel(api: api, defaults: defaults())
        await model.load()
        api.fail("libraries", with: ABSError.offline)
        await model.load()
        #expect(model.isOffline && !model.books.isEmpty)
        api.fail("libraries", with: nil)
        await model.load(ifOlderThan: 300)
        #expect(!model.isOffline)
    }

    @Test func aCancelledLoadShowsNothing() async {
        let api = FakeLibraryAPI()
        api.fail("libraries", with: CancellationError())
        let model = LibraryModel(api: api, defaults: defaults())
        await model.load()
        #expect(model.error == nil && !model.isLoading)
        api.fail("libraries", with: nil)
        await model.load()
        api.fail("books", with: CancellationError())
        await model.choose(model.libraries[1])
        #expect(model.error == nil)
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
        // Still there for the system's offer to save it, until the form is gone.
        #expect(model.password == "pw")
        model.forgetPassword()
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
        #expect(model.serverCheck == .problem("AudioLibrary needs an https address."))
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
        #expect(model.state == .failed("AudioLibrary needs an https address."))
        #expect(SignInModel.message(for: ABSError.serverTooOld("2.19.4")) == "This server runs Audiobookshelf 2.19.4. AudioLibrary needs 2.26.0 or later.")
    }

    @Test func aLinkFillsInOnlyAnAddressNobodyTyped() {
        let model = SignInModel(transport: FakeTransport.routes([:]))
        model.username = "demo"
        model.prefill("books.example.com")
        #expect(model.address == "books.example.com" && model.username == "demo" && model.password.isEmpty)
        model.prefill("other.example.com")
        #expect(model.address == "other.example.com")
        model.address = "mine.example.com"
        model.prefill("books.example.com")
        #expect(model.address == "mine.example.com")
    }

    @Test func aFilledInAddressIsCheckedOnlyOnceChanged() async {
        let model = SignInModel(transport: FakeTransport.routes(["/status": (200, "status")]))
        model.prefill("books.example.com")
        await model.checkServer()
        #expect(model.serverCheck == .none)
        model.address = "books.example.com/abs"
        await model.checkServer()
        #expect(model.serverCheck != .none)
    }

    @Test func aCancelledSignInOrCheckShowsNothing() async {
        let model = SignInModel(transport: FakeTransport { _ in throw URLError(.cancelled) })
        model.address = "books.example.com"
        model.username = "demo"
        model.password = "pw"
        await model.checkServer()
        #expect(model.serverCheck == .none)
        #expect(await model.signIn() == nil)
        #expect(model.state == .editing)
    }

    @Test func saysWhatIsWrongWithTheAddress() async {
        let sentOn = SignInModel(transport: FakeTransport { _ in throw ABSError.redirected("www.example.com") })
        sentOn.address = "books.example.com"
        await sentOn.checkServer()
        #expect(sentOn.serverCheck == .problem("This server sends you to www.example.com. Use that address."))
        let ownCertificate = SignInModel(transport: FakeTransport { _ in throw URLError(.serverCertificateUntrusted) })
        ownCertificate.address = "books.example.com"
        await ownCertificate.checkServer()
        #expect(ownCertificate.serverCheck == .problem("This server's certificate isn't trusted by this device."))
    }

    @Test func signingInAgainStartsWithTheAddressAndNameFilledIn() throws {
        let model = SignInModel(transport: FakeTransport { _ in HTTPResponse(status: 500, body: Data()) })
        var known = Sample.credentials()
        model.fill(from: known)
        #expect(model.address == "books.example.com" && model.username == "demo")
        known.server = try ServerAddress(parsing: "books.example.com:13378/abs")
        model.fill(from: known)
        #expect(model.address == "books.example.com:13378/abs")
    }

    @Test func aProblemAfterSigningInIsShown() {
        let model = SignInModel(transport: FakeTransport { _ in HTTPResponse(status: 500, body: Data()) })
        model.couldNotSave()
        #expect(model.state == .failed("Couldn't save your sign-in on this device."))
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
