import Foundation
import Testing
@testable import UnfoldKit

/// Audiobookshelf's playlists and series, as read in its source for 3.0.0, and the library they are in.
final class FakeShelves: UpNextAPI, LibraryAPI, @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private let server: FakeServer
    private var made = 0
    private var held: [(playlist: Playlist, library: String)] = []
    private var catalogue: [(book: UpNextBook, library: String, series: [(String, String?)])] = []
    private var log: [String] = []
    private var refusal: Int?
    private var between: (@Sendable () -> Void)?

    init(_ server: FakeServer) { self.server = server }

    var calls: [String] { lock.withLock { log } }
    /// The server says no to everything about playlists.
    var refusesPlaylists: Int? {
        get { lock.withLock { refusal } }
        set { lock.withLock { refusal = newValue } }
    }
    /// Done once, just before the next reorder or creation gets there.
    var meanwhile: (@Sendable () -> Void)? {
        get { lock.withLock { between } }
        set { lock.withLock { between = newValue } }
    }

    func addBook(_ id: String, series: [(String, String?)] = [], library: String = "a", tracks: [Double] = [100], isPlayable: Bool = true) {
        lock.withLock {
            server.addBook(id, tracks: tracks)
            let book = UpNextBook(id: id, title: "Title \(id)", author: "Ben Example", duration: tracks.reduce(0, +), size: 1_000_000_000,
                                  seriesName: series.map(\.0).joined(separator: ", "), isPlayable: isPlayable)
            catalogue.removeAll { $0.book.id == id }
            catalogue.append((book, library, series))
        }
    }
    func deleteBook(_ id: String) {
        lock.withLock {
            catalogue.removeAll { $0.book.id == id }
            for i in held.indices { held[i].playlist = with(held[i].playlist, held[i].playlist.bookIDs.filter { $0 != id }) }
            held.removeAll { $0.playlist.bookIDs.isEmpty }
        }
    }
    /// A playlist made in the web app, or on another device.
    func put(_ name: String, _ ids: [String], description: String? = nil, library: String = "a") {
        lock.withLock {
            made += 1
            held.append((with(Playlist(id: "list-\(made)", name: name, description: description, createdAt: Double(made), bookIDs: [], books: []), ids), library))
        }
    }
    func rename(_ name: String) {
        lock.withLock {
            guard let i = held.firstIndex(where: { $0.playlist.isUpNext }) else { return }
            let old = held[i].playlist
            held[i].playlist = Playlist(id: old.id, name: name, description: old.description, createdAt: old.createdAt, bookIDs: old.bookIDs, books: old.books)
        }
    }
    var lists: [[String]] { lock.withLock { held.map(\.playlist.bookIDs) } }
    var upNext: [String]? { lock.withLock { held.first { $0.playlist.isUpNext }?.playlist.bookIDs } }

    private func with(_ playlist: Playlist, _ ids: [String]) -> Playlist {
        Playlist(id: playlist.id, name: playlist.name, description: playlist.description, createdAt: playlist.createdAt, bookIDs: ids,
                 books: ids.compactMap { id in catalogue.first { $0.book.id == id }?.book })
    }
    private func check(_ call: String, playlists: Bool = true) throws {
        log.append(call)
        if !server.signal { throw ABSError.offline }
        if playlists, let refusal { throw ABSError.server(refusal) }
    }
    private func index(_ id: String) throws -> Int {
        guard let i = held.firstIndex(where: { $0.playlist.id == id }) else { throw ABSError.server(404) }
        return i
    }
    private func comeBetween() {
        let act = lock.withLock { () -> (@Sendable () -> Void)? in
            defer { between = nil }
            return between
        }
        act?()
    }

    func playlists(in libraryID: String) async throws -> [Playlist] {
        try lock.withLock {
            try check("lists")
            return held.filter { $0.library == libraryID }.map(\.playlist).sorted { $0.name < $1.name }
        }
    }
    func collections(in libraryID: String) async throws -> [Playlist] {
        try lock.withLock {
            try check("collections", playlists: false)
            return [with(Playlist(id: "col", name: "Prizes", description: nil, createdAt: 0, bookIDs: [], books: []), ["p3"])]
        }
    }
    func playlist(_ id: String) async throws -> Playlist {
        try lock.withLock {
            try check("list")
            return held[try index(id)].playlist
        }
    }
    func createUpNext(in libraryID: String, with bookIDs: [String]) async throws -> Playlist {
        comeBetween()
        return try lock.withLock {
            try check("create")
            guard bookIDs.allSatisfy({ id in catalogue.contains { $0.book.id == id && $0.library == libraryID } }) else { throw ABSError.server(400) }
            put(Playlist.upNextName, bookIDs, description: Playlist.mark, library: libraryID)
            return held.last!.playlist
        }
    }
    func add(_ bookIDs: [String], to playlistID: String) async throws -> Playlist {
        try lock.withLock {
            try check("add")
            let i = try index(playlistID)
            guard bookIDs.allSatisfy({ id in catalogue.contains { $0.book.id == id && $0.library == held[i].library } }) else { throw ABSError.server(400) }
            let old = held[i].playlist
            held[i].playlist = with(old, old.bookIDs + bookIDs.filter { !old.bookIDs.contains($0) })
            return held[i].playlist
        }
    }
    func remove(_ bookIDs: [String], from playlistID: String) async throws {
        try lock.withLock {
            try check("remove")
            let i = try index(playlistID)
            held[i].playlist = with(held[i].playlist, held[i].playlist.bookIDs.filter { !bookIDs.contains($0) })
            if held[i].playlist.bookIDs.isEmpty { held.remove(at: i) }
        }
    }
    func reorder(_ playlistID: String, to bookIDs: [String]) async throws -> Playlist {
        comeBetween()
        return try lock.withLock {
            try check("reorder")
            let i = try index(playlistID)
            guard bookIDs.count == held[i].playlist.bookIDs.count else { throw ABSError.server(400) }
            held[i].playlist = with(held[i].playlist, bookIDs)
            return held[i].playlist
        }
    }
    func deletePlaylist(_ id: String) async throws {
        try lock.withLock {
            try check("delete")
            held.remove(at: try index(id))
        }
    }
    func series(of bookID: String) async throws -> [SeriesRef] {
        try lock.withLock {
            try check("series", playlists: false)
            guard let entry = catalogue.first(where: { $0.book.id == bookID }) else { throw ABSError.server(404) }
            return entry.series.map { SeriesRef(id: $0.0, name: $0.0, libraryID: entry.library) }
        }
    }
    func books(in series: SeriesRef) async throws -> [SeriesBook] {
        try lock.withLock {
            try check("books", playlists: false)
            return catalogue.compactMap { entry in
                entry.series.first { $0.0 == series.id }.map { SeriesBook(book: entry.book, number: $0.1.flatMap(SeriesNumber.init)) }
            }
        }
    }

    func libraries() async throws -> [Library] {
        try lock.withLock {
            if !server.signal { throw ABSError.offline }
            return ["a", "b"].map { Library(id: $0, name: $0, mediaType: "book") }
        }
    }
    func allBooks(in libraryID: String, pageSize: Int) async throws -> [BookSummary] {
        lock.withLock {
            catalogue.filter { $0.library == libraryID }.map {
                BookSummary(id: $0.book.id, title: $0.book.title, author: $0.book.author, duration: $0.book.duration,
                            seriesName: $0.series.map { "\($0.0) #\($0.1 ?? "")" }.joined(separator: ", "))
            }
        }
    }
    func itemsInProgress() async throws -> [BookSummary] {
        try await allBooks(in: "a", pageSize: 200).filter { server.row($0.id).map { !$0.isFinished && $0.time > 0 } ?? false }
    }
    func progress() async throws -> [String: MediaProgress] {
        lock.withLock {
            var all: [String: MediaProgress] = [:]
            for id in catalogue.map(\.book.id) {
                if let row = server.row(id) {
                    all[id] = MediaProgress(libraryItemId: id, currentTime: row.time, duration: nil, isFinished: row.isFinished, lastUpdate: row.updatedAt,
                                            finishedAt: row.finishedAt)
                }
            }
            return all
        }
    }
}

/// A phone with the library, the player and Up Next put together as the app does it.
@MainActor
final class ListeningPhone {
    let phone: Phone
    let shelves: FakeShelves
    private let defaults = MemoryDefaults()
    private(set) var library: LibraryModel
    private(set) var upNext: UpNextModel
    var player: Player { phone.player }

    init(_ shelves: FakeShelves, _ server: FakeServer, _ clock: TestClock, name: String = "phone") {
        phone = Phone(server, clock, name: name)
        self.shelves = shelves
        (library, upNext) = Self.open(phone, shelves, clock, defaults)
    }

    private static func open(_ phone: Phone, _ shelves: FakeShelves, _ clock: TestClock, _ defaults: UserDefaults) -> (LibraryModel, UpNextModel) {
        let library = LibraryModel(api: shelves, defaults: defaults)
        let store = phone.store
        library.onProgress = { store.noteServerPlaces($0, for: "u1") }
        library.placeHere = { store.place(of: $0) }
        let upNext = UpNextModel(api: shelves, library: library, store: store, defaults: defaults, now: { clock.date })
        phone.player.onPlace = { library.note($0) }
        phone.player.onOpen = { upNext.opened($0) }
        phone.player.bookBefore = { upNext.bookBefore($0) }
        phone.player.nextBook = { upNext.next(whenSleepIs: $0) }
        return (library, upNext)
    }

    func relaunch() async {
        await phone.relaunch()
        (library, upNext) = Self.open(phone, shelves, phone.clock, defaults)
    }

    /// The library loads and the list after it, as when Unfold opens or comes to the front.
    func load() async {
        await library.load()
        await upNext.refresh()
    }

    func play(_ id: String) async {
        await player.play(id)
        await upNext.refresh()
    }

    /// Hears the book out, from two seconds before its end.
    func hearTheEnd() async {
        player.seek(to: player.duration - 2)
        await phone.hear(2)
        await upNext.refresh()
    }

    var playing: String? { player.session?.libraryItemId }
    var picked: [String] { upNext.picked.map(\.id) }
    var series: [String] { upNext.fromSeries.map(\.id) }
    var list: [String] { upNext.books.map(\.id) }
}

struct SeriesOrderTests {
    private func order(after id: String, _ numbers: [(String, String?)], places: [String: MediaProgress] = [:], unplayable: Set<String> = []) -> [String] {
        let books = numbers.map {
            SeriesBook(book: UpNextBook(id: $0.0, title: $0.0, author: "", duration: 1, isPlayable: !unplayable.contains($0.0)),
                       number: $0.1.flatMap(SeriesNumber.init))
        }
        return SeriesOrder.following(id, in: books, place: { places[$0] }).map(\.id)
    }
    private func place(_ time: Double, finished: Bool = false) -> MediaProgress {
        MediaProgress(libraryItemId: nil, currentTime: time, duration: nil, isFinished: finished)
    }

    @Test func numbersAreNumbersNotText() {
        #expect(order(after: "a", [("j", "10"), ("b", "2"), ("a", "1"), ("n", "1.5"), ("z", "0.5")]) == ["n", "b", "j"])
    }

    @Test(arguments: [("2", 2.0, 2.0), ("1.5", 1.5, 1.5), (" 03 ", 3, 3), (".5", 0.5, 0.5), ("1-3", 1, 3), ("4 – 6", 4, 6), ("2a", 2, 2), ("-1", -1, -1), ("#7", 7, 7)])
    func readsOddNumbers(text: String, first: Double, last: Double) {
        let number = SeriesNumber(text)
        #expect(number?.first == first && number?.last == last)
    }

    @Test(arguments: ["", " ", "prequel", "Book 2"]) func aTextThatIsNoNumberHasNoPlace(text: String) {
        #expect(SeriesNumber(text) == nil)
    }

    @Test func booksWithNoNumberAreLeftOut() {
        #expect(order(after: "a", [("a", "1"), ("x", nil), ("y", "special"), ("b", "2")]) == ["b"])
        #expect(order(after: "x", [("a", "1"), ("x", nil), ("b", "2")]) == [])
    }

    @Test func aBundleCountsAsAllItsBooks() {
        #expect(order(after: "three", [("three", "1-3"), ("b", "2"), ("d", "4"), ("e", "5"), ("both", "4-5"), ("f", "6")]) == ["d", "e", "f"])
    }

    @Test func aSecondEditionIsNotHeardTwice() {
        let books: [(String, String?)] = [("a", "1"), ("a2", "1"), ("b", "2"), ("b2", "2"), ("c", "3")]
        #expect(order(after: "a", books) == ["b", "c"])
        #expect(order(after: "a", books, places: ["b2": place(50)]) == ["b2", "c"])
        #expect(order(after: "a", books, places: ["b2": place(0, finished: true)]) == ["c"])
    }

    @Test func finishedAndLostBooksArePassedOver() {
        let books: [(String, String?)] = [("a", "1"), ("b", "2"), ("c", "3"), ("d", "4")]
        #expect(order(after: "a", books, places: ["b": place(9, finished: true)], unplayable: ["c"]) == ["d"])
        #expect(order(after: "d", books) == [])
    }
}

@MainActor
struct UpNextTests {
    let clock = TestClock()
    let server: FakeServer
    let shelves: FakeShelves
    let here: ListeningPhone

    init() {
        server = FakeServer(clock)
        shelves = FakeShelves(server)
        for (id, number) in [("s1", "1"), ("s2", "2"), ("s3", "3"), ("s4", "4")] { shelves.addBook(id, series: [("saga", number)]) }
        for id in ["p1", "p2", "p3"] { shelves.addBook(id) }
        here = ListeningPhone(shelves, server, clock)
    }

    // MARK: Order

    @Test func ownPicksComeFirstThenTheSeries() async {
        await here.load()
        #expect(here.list.isEmpty)
        await here.play("s2")
        #expect(here.list == ["s3", "s4"] && here.upNext.seriesName == "saga")
        await here.upNext.add(["p2"])
        await here.upNext.add(["p1"])
        #expect(here.picked == ["p2", "p1"] && here.series == ["s3", "s4"])
        #expect(shelves.upNext == ["p2", "p1"])
        // One from the series becomes a pick, and is there once.
        await here.upNext.add(["s4"])
        #expect(here.list == ["p2", "p1", "s4", "s3"] && here.upNext.problem == nil)
    }

    /// The row under the current book: what the player itself goes on with.
    @Test func whatFollowsABookIsWhatWillPlay() async {
        await here.load()
        await here.play("s2")
        func follower(_ id: String = "s2") -> String? { here.upNext.next(after: id) { _ in BookSummary(id: "other", title: "Other", author: "", duration: 1) }?.id }
        #expect(follower() == "s3" && here.upNext.next(whenSleepIs: .off) == "s3")
        await here.upNext.add(["p1"])
        #expect(follower() == "p1" && here.upNext.next(whenSleepIs: .off) == "p1")
        // For a book the list does not follow: the picks, and never the book itself.
        #expect(follower("x") == "p1" && follower("p1") == "other")
        here.upNext.continuesSeries = false
        #expect(follower() == "p1" && follower("p1") == nil)
        await here.upNext.remove(["p1"])
        #expect(follower() == nil && here.upNext.next(whenSleepIs: .off) == nil)
    }

    @Test func whatIsPlayingOrThereAlreadyCannotBeAdded() async {
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1"])
        #expect(!here.upNext.canAdd("s1") && !here.upNext.canAdd("p1") && here.upNext.canAdd("s2"))
        await here.upNext.add(["s1", "p1"])
        #expect(shelves.upNext == ["p1"])
    }

    @Test func picksCanBeMovedAndTakenOff() async {
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1", "p2", "p3"])
        await here.upNext.move(from: [2], to: 0)
        #expect(here.picked == ["p3", "p1", "p2"] && shelves.upNext == ["p3", "p1", "p2"])
        await here.upNext.move(from: [0], to: 3)
        #expect(here.picked == ["p1", "p2", "p3"] && shelves.upNext == ["p1", "p2", "p3"])
        await here.upNext.remove(["p2"])
        #expect(here.picked == ["p1", "p3"] && shelves.upNext == ["p1", "p3"])
        // The server deletes a playlist with its last book; the next pick makes a new one.
        await here.upNext.remove(["p1", "p3"])
        #expect(shelves.lists.isEmpty && here.picked.isEmpty)
        await here.upNext.add(["p2"])
        #expect(shelves.upNext == ["p2"] && here.picked == ["p2"])
    }

    @Test func theSeriesEndsWithTheLastBookThere() async {
        await here.load()
        await here.play("s4")
        #expect(here.list.isEmpty)
        await here.hearTheEnd()
        #expect(here.playing == nil && here.player.finished?.libraryItemId == "s4" && here.player.failure == nil)
    }

    @Test func aBookInTwoSeriesGoesOnInTheOneHeard() async {
        shelves.addBook("t1", series: [("world", "7"), ("witches", "2")])
        shelves.addBook("w8", series: [("world", "8")])
        shelves.addBook("wi1", series: [("witches", "1")])
        shelves.addBook("wi3", series: [("witches", "3")])
        server.set(100, in: "wi1", finished: true)
        await here.load()
        await here.play("t1")
        #expect(here.list == ["wi3"])
        // Once that one is out of books, the other goes on.
        shelves.deleteBook("wi3")
        await here.load()
        #expect(here.list == ["w8"])
    }

    @Test func withNothingPlayingItFollowsTheBookHeardLast() async {
        server.set(40, in: "p1")
        clock.advance(60)
        server.set(40, in: "s2")
        await here.load()
        #expect(here.list == ["s3", "s4"])
    }

    /// The last book of another series was heard elsewhere, and is called finished here with nothing playing.
    @Test func aBookOnlyMarkedAsFinishedWasNotHeard() async throws {
        shelves.addBook("w1", series: [("wood", "1")])
        server.set(40, in: "s2")
        clock.advance(60)
        try await FakeConnection(server: server, user: "u1").markFinished("w1", at: nil)
        await here.load()
        #expect(here.list == ["s3", "s4"])
    }

    /// A pick between two books of a series, or one chosen outright, leads back to it.
    @Test func aBookOutsideAnySeriesLeadsBackToTheSeries() async {
        server.set(40, in: "s2")
        await here.load()
        await here.play("p1")
        #expect(here.list == ["s2", "s3", "s4"])
        await here.hearTheEnd()
        #expect(here.playing == "s2" && here.player.elapsed == 40)
    }

    @Test func aSeriesHeardLongAgoIsLeftAlone() async {
        server.set(40, in: "s2")
        clock.advance(31 * 86_400)
        await here.load()
        await here.play("p1")
        #expect(here.list.isEmpty)
    }

    @Test func withoutTheSeriesOnlyPicksPlayOn() async {
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1"])
        #expect(here.upNext.continuesSeries)
        here.upNext.continuesSeries = false
        #expect(here.list == ["p1"])
        await here.hearTheEnd()
        #expect(here.playing == "p1")
        await here.hearTheEnd()
        #expect(here.playing == nil && server.playsOpened == ["s1", "p1"])
        await here.relaunch()
        await here.load()
        #expect(!here.upNext.continuesSeries && here.list.isEmpty)
        here.upNext.continuesSeries = true
        #expect(here.list == ["s2", "s3", "s4"])
    }

    // MARK: Heard again

    @Test func aSeriesHeardAgainPlaysThroughFinishedBooks() async {
        for id in ["s1", "s2", "s3"] { server.set(100, in: id, finished: true) }
        await here.load()
        await here.play("s1")
        #expect(here.player.elapsed == 0 && here.list == ["s2", "s3", "s4"])
        await here.phone.hear(20)
        await here.player.pause()
        // Its place is no longer finished on the server, and Unfold was closed: still heard again.
        await here.relaunch()
        await here.load()
        await here.play("s1")
        #expect(here.player.elapsed == 20 && here.list == ["s2", "s3", "s4"])
        await here.hearTheEnd()
        #expect(here.playing == "s2" && here.player.elapsed == 0 && here.list == ["s3", "s4"])
    }

    @Test func goingOnToANewBookIsNotHearingAgain() async {
        server.set(100, in: "s1", finished: true)
        server.set(100, in: "s3", finished: true)
        await here.load()
        await here.play("s2")
        #expect(here.list == ["s4"])
        await here.play("s1")
        #expect(here.list == ["s2", "s3", "s4"])
        await here.play("s2")
        #expect(here.list == ["s4"])
    }

    @Test func aLastBookPlayedOnceMoreIsHeardAgain() async {
        shelves.addBook("s4", series: [("saga", "4")])
        server.set(100, in: "s4", finished: true)
        await here.load()
        await here.play("s3")
        await here.hearTheEnd()
        #expect(here.playing == nil && here.list.isEmpty)
        await here.play("s3")
        #expect(here.playing == "s3" && here.list == ["s4"])
    }

    // MARK: Speed

    @Test func theNextOfASeriesTakesTheSpeed() async {
        await here.load()
        await here.play("s1")
        here.player.setSpeed(1.5)
        await here.upNext.add(["p1"])
        await here.hearTheEnd()
        // A pick outside the series starts at the usual speed, and the series goes on at its own.
        #expect(here.playing == "p1" && here.player.speed == 1)
        await here.hearTheEnd()
        #expect(here.playing == "s2" && here.player.speed == 1.5 && here.phone.engine.rate == 1.5)
        // Kept, as if it had been set there.
        here.player.setSpeed(1.2)
        await here.play("s1")
        #expect(here.player.speed == 1.5)
        await here.play("s2")
        #expect(here.player.speed == 1.2)
    }

    @Test func aBooksOwnSpeedStays() async {
        await here.load()
        await here.play("s2")
        here.player.setSpeed(1.3)
        here.player.setSpeed(1)
        await here.play("s1")
        here.player.setSpeed(2)
        await here.hearTheEnd()
        #expect(here.playing == "s2" && here.player.speed == 1)
        await here.hearTheEnd()
        #expect(here.playing == "s3" && here.player.speed == 1)
    }

    @Test func theNextOfASeriesTakesVoiceBoost() async {
        await here.load()
        await here.play("s1")
        here.player.setVoiceBoost(true)
        await here.upNext.add(["p1"])
        await here.hearTheEnd()
        #expect(here.playing == "p1" && !here.player.hasVoiceBoost)
        await here.hearTheEnd()
        #expect(here.playing == "s2" && here.player.hasVoiceBoost && here.phone.engine.isBoosted)
        // Off is a choice of its own, which stays.
        here.player.setVoiceBoost(false)
        await here.play("s1")
        #expect(here.player.hasVoiceBoost)
        await here.play("s2")
        #expect(!here.player.hasVoiceBoost)
    }

    // MARK: From a playlist

    @Test func aPlaylistPlaysOnFromTheBookTapped() async throws {
        shelves.put("Winter", ["p2", "s3", "p1", "p3"])
        await here.load()
        await here.play("s1")
        await here.upNext.add(["s4", "p1"])
        let lists = try await here.upNext.otherLists()
        #expect(lists.map(\.name) == ["Winter", "Prizes"])
        let winter = lists[0].books.map(\.id)
        await here.play("s3")
        await here.upNext.goOn(through: winter, after: "s3")
        // The ones after it, then the picks there were. One in both is there once.
        #expect(here.picked == ["p1", "p3", "s4"] && here.upNext.problem == nil)
        await here.hearTheEnd()
        #expect(here.playing == "p1" && shelves.lists == [["p2", "s3", "p1", "p3"], ["p3", "s4"]])
    }

    @Test func theLastBookOfAPlaylistBringsNothing() async {
        await here.load()
        await here.play("p3")
        await here.upNext.goOn(through: ["p1", "p3"], after: "p3")
        #expect(here.picked.isEmpty && shelves.lists.isEmpty)
        await here.play("p1")
        await here.upNext.goOn(through: ["p1", "p3"], after: "p1")
        #expect(here.picked == ["p3"] && shelves.upNext == ["p3"])
    }

    // MARK: The end of a book

    @Test func theNextBookPlaysByItselfAndOnce() async {
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1"])
        await here.hearTheEnd()
        #expect(here.playing == "p1" && here.player.isPlaying && !here.player.isMovingOn)
        #expect(server.playsOpened == ["s1", "p1"] && server.row("s1")?.isFinished == true)
        // It left the list as it began, on the server too.
        #expect(here.list == ["s2", "s3", "s4"] && shelves.upNext == nil)
        await here.hearTheEnd()
        #expect(here.playing == "s2" && server.playsOpened == ["s1", "p1", "s2"])
    }

    @Test func anEndToldTwiceStartsOneBook() async {
        await here.load()
        await here.play("s1")
        here.player.seek(to: 99)
        async let first: Void = here.player.handle(.trackEnded(0))
        async let second: Void = here.player.handle(.trackEnded(0))
        _ = await (first, second)
        #expect(server.playsOpened == ["s1", "s2"] && here.playing == "s2" && here.player.failure == nil)
    }

    @Test func theNextBookStartsAtItsOwnPlace() async {
        server.set(33, in: "s2")
        await here.load()
        await here.play("s1")
        await here.hearTheEnd()
        #expect(here.playing == "s2" && here.player.elapsed == 33 && server.time(in: "s2") == 33)
        #expect(server.row("s2")?.isFinished == false)
    }

    @Test func aFileCutShortNeverMovesOn() async {
        shelves.addBook("s1", series: [("saga", "1")], tracks: [7200])
        await here.load()
        await here.play("s1")
        here.player.seek(to: 3000)
        await here.player.handle(.trackEnded(0))
        #expect(here.playing == "s1" && here.player.elapsed == 3000 && !here.player.isPlaying)
        #expect(server.playsOpened == ["s1"] && server.row("s1")?.isFinished != true)
    }

    @Test func sleepingAtTheEndOfTheChapterStopsThere() async {
        await here.load()
        await here.play("s1")
        here.player.sleepAtEndOfChapter()
        await here.hearTheEnd()
        #expect(here.playing == nil && here.player.sleep == .off && here.list == ["s2", "s3", "s4"])
    }

    /// The minutes left used to end with the book, and the next one would have played all night.
    @Test func aTimerGoesOnInTheNextBook() async {
        await here.load()
        await here.play("s1")
        here.player.setSleep(.remaining(20))
        await here.hearTheEnd()
        #expect(here.playing == "s2" && here.player.sleep == .remaining(18))
        await here.phone.hear(18)
        #expect(!here.player.isPlaying && here.playing == "s2" && here.player.sleep == .off)
    }

    @Test func whatTheListenerDoesInBetweenWins() async {
        await here.load()
        await here.play("s1")
        server.answerPlay(of: "s2", .late)
        here.player.seek(to: 99)
        let ending = Task { await here.player.handle(.trackEnded(0)) }
        while !here.player.isMovingOn || server.playsOpened.count < 2 { await Task.yield() }
        await here.player.pause()
        await ending.value
        #expect(here.playing == nil && !here.player.isPlaying && !here.player.isMovingOn)
    }

    /// The next book may have been asked for before the tap. It must not play. Should its question reach the
    /// server last, that ends the session of the book tapped, and still nothing heard is lost.
    @Test(arguments: [false, true]) func aBookTappedAsOneEndsIsTheOneThatPlays(losesItsSession: Bool) async {
        await here.load()
        await here.play("s1")
        here.player.seek(to: 99)
        let ending = Task { await here.player.handle(.trackEnded(0)) }
        while !here.player.isMovingOn { await Task.yield() }
        await here.player.play("p1")
        await ending.value
        #expect(here.playing == "p1" && here.player.isPlaying)
        #expect(server.row("s1")?.isFinished == true)
        if losesItsSession { server.restart() }
        await here.phone.hear(30)
        await here.player.pause()
        #expect(here.playing == "p1" && server.time(in: "p1") == 30 && server.listened == 30, "\(server.playsOpened)")
        #expect(server.row("s2") == nil)
    }

    @Test func aBookFinishedOnAnotherDeviceIsPassedOver() async {
        await here.load()
        await here.play("s1")
        server.set(100, in: "s2", finished: true)
        await here.load()
        #expect(here.list == ["s3", "s4"])
    }

    /// Chosen by the listener, so heard again, from the start.
    @Test func aPickAlreadyFinishedPlaysFromItsStart() async {
        server.set(100, in: "p1", finished: true)
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1"])
        #expect(here.list.first == "p1")
        await here.hearTheEnd()
        #expect(here.playing == "p1" && here.player.elapsed == 0)
    }

    @Test func lostAndDeletedBooksArePassedOver() async {
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1", "p2", "p3"])
        shelves.addBook("p1", isPlayable: false)
        shelves.deleteBook("p2")
        shelves.addBook("s2", series: [("saga", "2")], isPlayable: false)
        shelves.put("Other", ["p1"])
        await here.load()
        #expect(!here.list.contains("p2") && !here.series.contains("s2"))
    }

    // MARK: No connection

    @Test func offlineTheNextDownloadedBookPlaysAndTheServerHearsLater() async throws {
        for id in ["s1", "p1", "s2"] { try here.phone.download(id) }
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1"])
        await here.phone.callsEnd()
        server.signal = false
        // Unfold is opened again with no connection: the list is still there.
        await here.relaunch()
        await here.load()
        #expect(here.list == ["p1", "s2", "s3", "s4"])
        await here.play("s1")
        await here.hearTheEnd()
        #expect(here.playing == "p1" && here.player.isPlaying && here.list == ["s2", "s3", "s4"])
        await here.hearTheEnd()
        #expect(here.playing == "s2")
        // A book that isn't here can't play. Nothing after it is played instead.
        await here.hearTheEnd()
        #expect(here.playing == nil && here.player.failure?.hasPrefix("No connection") == true && !here.player.isMovingOn)
        #expect(shelves.upNext == ["p1"])
        server.signal = true
        await here.phone.comesToTheFront()
        await here.load()
        #expect(shelves.upNext == nil && here.list == ["s3", "s4"])
    }

    @Test func offlineOnlyTakingOffWorks() async {
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1", "p2"])
        server.signal = false
        await here.upNext.add(["p3"])
        #expect(here.picked == ["p1", "p2"] && here.upNext.problem == ABSError.offline.message)
        await here.upNext.move(from: [1], to: 0)
        #expect(here.picked == ["p1", "p2"])
        await here.upNext.remove(["p1"])
        #expect(here.picked == ["p2"] && shelves.upNext == ["p1", "p2"])
        server.signal = true
        // Taken off and then added again: it is there.
        await here.upNext.add(["p1"])
        #expect(here.picked == ["p2", "p1"] && shelves.upNext == ["p2", "p1"] && here.upNext.problem == nil)
    }

    /// 600 books, 100 of them picked, and a series of 200. The screen waits for each of these.
    @Test func aLongListIsQuick() async {
        for number in 1...600 {
            shelves.addBook("n\(number)", series: number <= 200 ? [("endless", "\(number)")] : [])
            if number.isMultiple(of: 2) { server.set(Double(number % 90), in: "n\(number)") }
        }
        await here.load()
        await here.play("n1")
        await here.upNext.add((301...400).map { "n\($0)" })
        #expect(here.picked.count == 100 && here.series.count == 199)
        var longest = 0.0
        func step(_ work: () -> Void) {
            let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            work()
            longest = max(longest, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began) / 1e9)
        }
        step { _ = here.upNext.next(whenSleepIs: .off) }
        step { here.upNext.opened("n301") }
        step { here.upNext.continuesSeries = false }
        step { here.upNext.continuesSeries = true }
        #expect(here.picked.count == 99)
        #expect(longest < 0.1, "\(longest)")
    }

    // MARK: Two devices, and other playlists

    @Test func twoDevicesHaveOneList() async {
        let other = ListeningPhone(shelves, server, clock, name: "tablet")
        await here.load()
        await other.load()
        await here.play("s1")
        await here.upNext.add(["p1"])
        await other.upNext.add(["p2"])
        #expect(shelves.lists == [["p1", "p2"]] && other.picked == ["p1", "p2"])
        // One reorders while the other adds and takes off.
        await here.load()
        shelves.meanwhile = { [shelves] in
            shelves.deleteBook("p1")
        }
        await here.upNext.add(["p3"])
        await here.upNext.move(from: [2], to: 0)
        #expect(shelves.upNext == ["p3", "p2"] && here.picked == ["p3", "p2"] && here.upNext.problem == nil)
        await other.load()
        #expect(other.picked == ["p3", "p2"])
    }

    @Test func twoListsMadeAtOnceBecomeOne() async {
        await here.load()
        shelves.meanwhile = { [shelves] in shelves.put("Up Next", ["p2"], description: Playlist.mark) }
        await here.upNext.add(["p1"])
        #expect(shelves.lists == [["p2", "p1"]] && here.picked == ["p2", "p1"])
    }

    @Test func aListWithTheSameNameIsNotTouched() async {
        shelves.put("Up Next", ["p3"], description: "For the summer")
        await here.load()
        #expect(here.picked.isEmpty)
        await here.upNext.add(["p1"])
        #expect(shelves.lists == [["p3"], ["p1"]])
        // Renamed in the web app, it is still the one.
        shelves.rename("Next!")
        let other = ListeningPhone(shelves, server, clock, name: "tablet")
        await other.load()
        #expect(other.picked == ["p1"])
    }

    @Test func eachLibraryHasItsOwnPicks() async throws {
        shelves.addBook("k1", library: "b")
        await here.load()
        await here.upNext.add(["p1"])
        await here.library.choose(try #require(here.library.libraries.last))
        await here.upNext.refresh()
        #expect(here.picked.isEmpty)
        await here.upNext.add(["k1"])
        await here.library.choose(try #require(here.library.libraries.first))
        await here.upNext.refresh()
        #expect(here.picked == ["p1"] && shelves.lists == [["p1"], ["k1"]])
    }

    /// An account kept out, or a server with no playlists: the series still plays on.
    @Test(arguments: [403, 404]) func withNoPlaylistsTheSeriesIsStillThere(status: Int) async {
        shelves.refusesPlaylists = status
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1"])
        #expect(here.list == ["s2", "s3", "s4"] && here.upNext.problem == "Your server doesn't let this account keep Up Next.")
        await here.hearTheEnd()
        #expect(here.playing == "s2")
    }

    @Test func anotherAccountNeverGetsThisList() async {
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1"])
        let old = here.upNext
        here.phone.store.claim(for: "u2")
        await old.refresh()
        #expect(UpNextModel(api: shelves, library: LibraryModel(api: shelves), store: here.phone.store).books.isEmpty)
    }

    @Test func theWidgetIsToldOfEachChange() async {
        var told: [[String]] = []
        here.upNext.onChange = { told.append($0.prefix(3).map(\.id)) }
        await here.load()
        await here.play("s1")
        await here.upNext.add(["p1"])
        await here.load()
        #expect(told == [["s2", "s3", "s4"], ["p1", "s2", "s3"]])
    }
}

struct UpNextRouteTests {
    private static let book = """
    {"id":"b2","libraryId":"lib","isMissing":false,"isInvalid":false,"media":{"duration":95.5,"size":380432,"metadata":\
    {"title":"Two","authorName":"Ada Example","seriesName":"Saga #2, Other","series":[{"id":"ser","name":"Saga","sequence":"2"},{"id":"oth","name":"Other","sequence":null}]}}}
    """
    private static let list = """
    {"id":"pl","name":"Up Next","libraryId":"lib","userId":"u1","description":"The books up next in Unfold.","lastUpdate":2,"createdAt":1,\
    "items":[{"libraryItemId":"b2","libraryItem":\(book)},{"libraryItemId":"odd","libraryItem":{"id":"odd"}}]}
    """

    private func client(_ body: String) -> (ABSClient, FakeTransport) {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data(body.utf8)) }
        return (ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net), transport: net), net)
    }

    @Test func readsAListAndItsBooks() async throws {
        let (client, net) = client("{\"results\":[\(Self.list),{\"odd\":1}],\"total\":2}")
        let lists = try await client.playlists(in: "lib")
        #expect(net.requests.map(\.path) == ["/api/libraries/lib/playlists"])
        let list = try #require(lists.first)
        #expect(lists.count == 1 && list.isUpNext && list.bookIDs == ["b2", "odd"])
        #expect(list.books == [UpNextBook(id: "b2", title: "Two", author: "Ada Example", duration: 95.5, size: 380432, seriesName: "Saga #2, Other")])
    }

    @Test func readsACollectionAsAList() async throws {
        let (client, net) = client("{\"results\":[{\"id\":\"c\",\"name\":\"Prizes\",\"books\":[\(Self.book)]}],\"total\":1}")
        let list = try #require(try await client.collections(in: "lib").first)
        #expect(net.requests.map(\.path) == ["/api/libraries/lib/collections"])
        #expect(list.name == "Prizes" && list.books.map(\.id) == ["b2"] && !list.isUpNext)
    }

    @Test func sendsEachChangeAsTheServerWantsIt() async throws {
        let (client, net) = client(Self.list)
        _ = try await client.createUpNext(in: "lib", with: ["b1"])
        _ = try await client.add(["b2"], to: "pl")
        try await client.remove(["b2"], from: "pl")
        _ = try await client.reorder("pl", to: ["b2", "b1"])
        try await client.deletePlaylist("pl")
        #expect(net.requests.map { "\($0.httpMethod ?? "") \($0.path)" } == [
            "POST /api/playlists", "POST /api/playlists/pl/batch/add", "POST /api/playlists/pl/batch/remove", "PATCH /api/playlists/pl", "DELETE /api/playlists/pl",
        ])
        let made = net.requests[0].bodyJSON
        #expect(made["name"] as? String == "Up Next" && made["libraryId"] as? String == "lib" && made["description"] as? String == Playlist.mark)
        #expect((net.requests[3].bodyJSON["items"] as? [[String: String]])?.map { $0["libraryItemId"] } == ["b2", "b1"])
        #expect(net.requests[4].httpBody == nil)
    }

    @Test func findsTheSeriesOfABookAndItsBooks() async throws {
        let (one, _) = client(Self.book)
        let series = try await one.series(of: "b2")
        #expect(series == [SeriesRef(id: "ser", name: "Saga", libraryID: "lib"), SeriesRef(id: "oth", name: "Other", libraryID: "lib")])
        // In a list of a series' books the server sends that series alone.
        let listed = Self.book.replacingOccurrences(of: #""series":\[.*\]"#, with: #""series":{"id":"ser","name":"Saga","sequence":"1.5"}"#, options: .regularExpression)
        let (all, net) = client("{\"results\":[\(listed)],\"total\":1}")
        let books = try await all.books(in: series[0])
        #expect(books.map(\.number?.first) == [1.5])
        #expect(net.requests.first?.url?.query()?.contains("filter=series.\(Data("ser".utf8).base64EncodedString())") == true)
    }
}
