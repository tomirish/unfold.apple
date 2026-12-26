import Foundation
import Testing
@testable import UnfoldKit

private func book(_ id: String, in series: String = "", isPlayable: Bool = true) -> BookSummary {
    BookSummary(id: id, title: "Title \(id)", author: "Ben Example", duration: 3600, seriesName: series, isPlayable: isPlayable)
}

private func done(at time: Double? = 0) -> MediaProgress {
    MediaProgress(libraryItemId: nil, currentTime: 3600, duration: 3600, isFinished: true, lastUpdate: time)
}

private let begun = MediaProgress(libraryItemId: nil, currentTime: 60, duration: 3600, isFinished: false, lastUpdate: 9)

private func rows(_ books: [BookSummary], _ places: [String: MediaProgress] = [:], upNext: Set<String> = [], day: String = "2026-12-25") -> HomeShelves {
    HomeShelves(books: Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) }), shelves: Shelves(books: books, names: LibraryNames(), authors: []),
                places: places, upNext: upNext, day: day)
}

/// The listener's own order, and what is on.
struct HomeLayoutTests {
    @Test func aNewListenerHasFiveRows() {
        let layout = HomeLayout()
        #expect(layout.rows.filter { layout[$0] } == [.continueListening, .upNext, .continueSeries, .recentlyAdded, .discover])
        #expect(layout.rows == HomeRow.all)
    }

    @Test func continueListeningCanMoveAndNotGo() {
        var layout = HomeLayout()
        layout[.continueListening] = false
        #expect(layout[.continueListening])
        layout.move(from: [0], to: 3)
        #expect(layout.rows.prefix(3) == [.upNext, .continueSeries, .continueListening])
        layout.move(from: [2], to: 0)
        #expect(layout == HomeLayout())
    }

    @Test func rowsMoveAsAListMovesThem() {
        var layout = HomeLayout()
        var list = layout.rows
        let two = list.remove(at: 1), four = list.remove(at: 3)
        list.insert(contentsOf: [two, four], at: 5 - 1)
        layout.move(from: [1, 4], to: 6)
        #expect(layout.rows == list)
    }

    @Test func whatIsKeptComesBack() {
        var layout = HomeLayout()
        layout[.discover] = false
        layout[.listenAgain] = true
        layout.move(from: [6], to: 1)
        #expect(HomeLayout(kept: layout.kept) == layout)
    }

    @Test func aWidePageHasThemTwoByTwo() {
        #expect(HomeRow.pairs([.continueListening, .upNext, .discover]) == [[.continueListening, .upNext], [.discover]])
        #expect(HomeRow.pairs([]).isEmpty)
    }

    /// Kept by another version of Unfold: one row it doesn't know, one twice, and some it never heard of.
    @Test func aStrangeListStillHasEveryRowOnce() {
        let layout = HomeLayout(kept: ["-discover", "somethingNew", "thisWeek", "upNext", "-upNext", "-continueListening"])
        #expect(layout.rows == [.discover, .upNext, .continueListening, .continueSeries, .recentlyAdded, .listenAgain, .downloaded])
        #expect(!layout[.discover] && layout[.upNext] && layout[.continueListening] && layout[.recentlyAdded] && !layout[.downloaded])
    }
}

/// The next book of each series, and books of nothing begun yet.
struct HomeShelvesTests {
    private let three = [book("n1", in: "North #1"), book("n2", in: "North #2"), book("n3", in: "North #3"),
                         book("s1", in: "South #1"), book("s2", in: "South #2"), book("e1", in: "East #1"), book("e2", in: "East #2")]

    @Test func eachSeriesGoesOnTheLastHeardFirst() {
        let home = rows(three, ["n1": done(at: 1), "n2": done(at: 2), "s1": done(at: 5)])
        #expect(home.continueSeries.map(\.id) == ["s2", "n3"])
        #expect(home.seriesLines == ["s2": "Book 2 of 2", "n3": "Book 3 of 3"])
    }

    @Test func aSeriesWithABookInProgressOrHeardOutStaysAway() {
        #expect(rows(three, ["n1": done(), "n2": begun, "s1": done(), "s2": done()]).continueSeries.isEmpty)
        #expect(rows(three, ["n1": begun]).continueSeries.isEmpty)
    }

    /// Book 3 was tapped by accident and book 2 is the next one all the same.
    @Test func aFewSecondsOfABookPutAwayDoNotHideTheSeries() {
        func heard(_ time: Double, isHidden: Bool?) -> MediaProgress {
            MediaProgress(libraryItemId: nil, currentTime: time, duration: 100, isFinished: false, lastUpdate: 9, isHidden: isHidden)
        }
        #expect(rows(three, ["n1": done(at: 1), "n2": heard(7, isHidden: true)]).continueSeries.map(\.id) == ["n2"])
        #expect(rows(three, ["n1": done(at: 1), "n3": heard(20, isHidden: true)]).continueSeries.map(\.id) == ["n2"])
        // Still in Continue Listening, or really begun.
        #expect(rows(three, ["n1": done(at: 1), "n2": heard(7, isHidden: nil)]).continueSeries.isEmpty)
        #expect(rows(three, ["n1": done(at: 1), "n2": heard(60, isHidden: true)]).continueSeries.isEmpty)
    }

    @Test func aBookInUpNextIsInNoOtherRow() {
        let home = rows(three, ["n1": done(at: 1), "s1": done(at: 2)], upNext: ["n2", "e1"])
        #expect(home.continueSeries.map(\.id) == ["s2"])
        #expect(home.discover.isEmpty)
    }

    @Test func theNextBookOfTwoSeriesIsThereOnce() {
        let home = rows([book("a", in: "North #1"), book("b", in: "South #1"), book("c", in: "North #2, South #2")], ["a": done(at: 1), "b": done(at: 2)])
        #expect(home.continueSeries.map(\.id) == ["c"])
    }

    /// Marked finished here a moment ago, the server's time is not known yet.
    @Test func aSeriesJustFinishedComesFirst() {
        #expect(rows(three, ["n1": done(at: 7), "s1": done(at: nil)]).continueSeries.map(\.id) == ["s2", "n2"])
    }

    @Test func theLineSaysNoMoreThanIsKnown() {
        let home = rows([book("a", in: "North #8"), book("b", in: "North #9"), book("c", in: "South"), book("d", in: "South")],
                        ["a": done(), "c": done()])
        #expect(Set(home.continueSeries.map(\.id)) == ["b", "d"])
        #expect(home.seriesLines == ["b": "Book 9"])
    }

    @Test func discoverHasOnlyFirstBooksOfWhatIsNew() {
        let all = three + [book("alone"), book("heard"), book("lost", isPlayable: false), book("half")]
        let home = rows(all, ["n1": done(), "heard": done(), "half": begun])
        #expect(Set(home.discover.map(\.id)) == ["s1", "e1", "alone"])
    }

    /// A first book that was lost on the server must not hide the series.
    @Test func theFirstBookIsTheFirstThatPlays() {
        #expect(rows([book("a", in: "North #1", isPlayable: false), book("b", in: "North #2")]).discover.map(\.id) == ["b"])
    }

    @Test func theNewestAndTheLastFinishedComeFirst() {
        let books = [("a", 1.0), ("b", 3), ("c", 2)].map { BookSummary(id: $0, title: $0, author: "", duration: 1, addedAt: $1) }
        let home = rows(books, ["a": done(at: 1), "b": begun, "c": done(at: 5)])
        #expect(home.recentlyAdded.map(\.id) == ["b", "c", "a"])
        #expect(home.listenAgain.map(\.id) == ["c", "a"])
    }

    @Test func thePicksStayForADay() {
        let many = (0..<200).map { book("b\($0)") }
        let today = rows(many).discover.map(\.id)
        #expect(today == rows(many.reversed()).discover.map(\.id))
        #expect(today.prefix(12) != rows(many, day: "2026-12-26").discover.map(\.id).prefix(12))
        // One that is begun goes, and the others stay in their order.
        #expect(rows(many, [today[3]: begun]).discover.map(\.id) == today.filter { $0 != today[3] })
    }
}

/// A server with one collection and one playlist, which counts what it is asked.
private final class FakeLists: HomeAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var answer: Result<[String], ABSError> = .success(["s3", "elsewhere", "n1"])
    var calls: [String] { lock.withLock { log } }
    func say(_ new: Result<[String], ABSError>) { lock.withLock { answer = new } }

    private func give(_ id: String, _ call: String) throws -> Playlist {
        try lock.withLock {
            log.append(call)
            return Playlist(id: id, name: "New Name", description: nil, createdAt: 0, bookIDs: try answer.get(), books: [])
        }
    }
    func collection(_ id: String) async throws -> Playlist { try give(id, "collection \(id)") }
    func playlist(_ id: String) async throws -> Playlist { try give(id, "playlist \(id)") }
}

/// The rows follow the library.
@MainActor
struct HomeModelTests {
    private struct Home {
        let shelves: FakeShelves
        let library: LibraryModel
        let browse: BrowseModel
        let upNext: UpNextModel
        let home: HomeModel
        let defaults: UserDefaults
        let lists: FakeLists
        let store: DownloadStore
        let clock: TestClock

        @MainActor func again() -> HomeModel {
            HomeModel(api: lists, library: library, browse: browse, upNext: upNext, store: store, defaults: defaults, now: { [clock] in clock.date })
        }
    }

    private func open() async -> Home {
        let shelves = FakeShelves(FakeServer(TestClock()))
        for n in 1...3 { shelves.addBook("n\(n)", series: [("North", "\(n)")]) }
        for n in 1...3 { shelves.addBook("s\(n)", series: [("South", "\(n)")]) }
        let defaults = UserDefaults(suiteName: "unfold-tests-\(UUID().uuidString)")!
        let library = LibraryModel(api: shelves, defaults: defaults), browse = BrowseModel(library: library, api: FakeBrowseAPI(), defaults: defaults)
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "unfold-tests-\(UUID().uuidString)"))
        let upNext = UpNextModel(api: shelves, library: library, store: store, defaults: defaults)
        let lists = FakeLists(), clock = TestClock()
        store.claim(for: "u1")
        let home = HomeModel(api: lists, library: library, browse: browse, upNext: upNext, store: store, defaults: defaults, now: { clock.date })
        await library.load()
        await home.settled()
        return Home(shelves: shelves, library: library, browse: browse, upNext: upNext, home: home, defaults: defaults, lists: lists, store: store, clock: clock)
    }

    private func place(_ id: String, _ time: Double, finished: Bool = false, at: Double = 1) -> MediaProgress {
        MediaProgress(libraryItemId: id, currentTime: time, duration: 100, isFinished: finished, lastUpdate: at)
    }

    @Test func aFinishedBookBringsTheNextOne() async {
        let all = await open()
        #expect(all.home.continueSeries.isEmpty && Set(all.home.discover.map(\.id)) == ["n1", "s1"])
        all.library.note(place("s1", 100, finished: true))
        await all.home.settled()
        #expect(all.home.continueSeries.map(\.id) == ["s2"])
        #expect(all.home.discover.map(\.id) == ["n1"])
    }

    /// The library hears of the place every 15 seconds.
    @Test func aBookThatPlaysOnChangesNothing() async {
        let all = await open()
        all.library.note(place("n1", 10))
        let turns = all.library.turns
        for time in stride(from: 15.0, to: 90, by: 15) { all.library.note(place("n1", time)) }
        #expect(all.library.turns == turns)
        all.library.note(place("n1", 100, finished: true))
        #expect(all.library.turns == turns + 1)
    }

    /// Played after all, it is in Continue Listening and nowhere else.
    @Test func aBookPutAwayAndPlayedLeavesContinueSeries() async {
        let all = await open()
        all.library.note(place("n1", 100, finished: true))
        all.library.recall("n2", told: MediaProgress(libraryItemId: "n2", currentTime: 7, duration: 100, isFinished: false, lastUpdate: 2, isHidden: true))
        await all.home.settled()
        #expect(all.home.continueSeries.map(\.id) == ["n2"])
        all.library.note(place("n2", 8, at: 3))
        await all.home.settled()
        #expect(all.home.continueSeries.isEmpty && all.library.continueListening.map(\.id) == ["n2"])
    }

    @Test func whatIsUpNextIsNotInContinueSeries() async {
        let all = await open()
        all.library.note(place("n1", 100, finished: true, at: 1))
        all.library.note(place("s1", 100, finished: true, at: 2))
        await all.home.settled()
        #expect(all.home.continueSeries.map(\.id) == ["s2", "n2"])
        await all.upNext.add(["n2"])
        await all.home.settled()
        #expect(all.upNext.books.contains { $0.id == "n2" })
        #expect(!all.home.continueSeries.contains { book in all.upNext.books.contains { $0.id == book.id } })
        // Without the row they would be nowhere.
        all.home.layout[.upNext] = false
        await all.home.settled()
        #expect(all.home.continueSeries.map(\.id) == ["s2", "n2"])
    }

    @Test func theChoicesAreKept() async {
        let all = await open()
        all.home.layout[.listenAgain] = true
        all.home.layout.move(from: [5], to: 0)
        let again = all.again()
        #expect(again.layout == all.home.layout && again.rows.first == .listenAgain)
    }

    private let classics = BookList(kind: .collection, id: "c1", name: "Classics", books: [book("n2"), book("s1")])
    private let row = HomeRow.list("c1")

    /// Another hour of the listener's, as when Unfold comes to the front again.
    private func ask(_ all: Home, after time: TimeInterval) async {
        all.clock.advance(time)
        await all.home.refreshLists()
        await all.home.settled()
    }

    @Test func aChosenListIsARowWithNoRequest() async {
        let all = await open()
        all.home.choose(classics)
        await all.home.settled()
        // After the last row that is on.
        #expect(all.home.rows.last == row && all.home.layout.rows.last == .downloaded)
        #expect(all.home.list("c1")?.books.map(\.id) == ["n2", "s1"])
        #expect(all.lists.calls.isEmpty)
        all.home.choose(classics)
        #expect(all.home.lists.isEmpty && all.home.layout == HomeLayout())
    }

    @Test func aListIsAskedForOnceAnHourAndOnlyWhenOn() async {
        let all = await open()
        await ask(all, after: 9000)
        all.home.choose(classics)
        await ask(all, after: 3000)
        #expect(all.lists.calls.isEmpty)
        await ask(all, after: 700)
        await ask(all, after: 60)
        #expect(all.lists.calls == ["collection c1"])
        #expect(all.home.list("c1")?.name == "New Name" && all.home.list("c1")?.books.map(\.id) == ["s3", "n1"])
        all.home.layout[row] = false
        await ask(all, after: 9000)
        #expect(all.lists.calls.count == 1)
        // A failure counts too, and the kept list stays.
        all.lists.say(.failure(.offline))
        all.home.layout[row] = true
        // Switched on, it is asked for by itself.
        for _ in 0..<500 where all.lists.calls.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        await ask(all, after: 60)
        #expect(all.lists.calls.count == 2 && all.home.list("c1")?.books.count == 2)
    }

    @Test func aPlaylistIsAskedForAsOne() async {
        let all = await open()
        all.home.choose(BookList(kind: .playlist, id: "p1", name: "Mine", books: []))
        await ask(all, after: 4000)
        #expect(all.lists.calls == ["playlist p1"])
    }

    @Test func aDeletedListLeavesHomeAndStaysAmongTheRows() async {
        let all = await open()
        all.home.choose(classics)
        all.lists.say(.failure(.server(404)))
        await ask(all, after: 4000)
        #expect(all.home.list("c1") == nil && all.home.lists.first?.isGone == true && all.home.layout.rows.contains(row))
        // The server was put back from a backup.
        all.lists.say(.success(["n1"]))
        await ask(all, after: 4000)
        #expect(all.home.list("c1")?.books.map(\.id) == ["n1"])
    }

    @Test func aListIsKeptOnTheDeviceForItsListener() async {
        let all = await open()
        all.home.choose(classics)
        let again = all.again()
        await again.settled()
        #expect(again.rows.last == row && again.list("c1")?.books.count == 2)
        all.store.claim(for: "u2")
        let other = all.again()
        #expect(other.lists.isEmpty && !other.layout.rows.contains(row))
    }

    @Test func theLibrarysOwnListsAreTakenOver() async {
        let all = await open()
        all.home.choose(classics)
        all.home.choose(BookList(kind: .playlist, id: "old", name: "Old", books: []))
        await all.home.settled()
        all.clock.advance(4000)
        await all.browse.loadLists()
        #expect(all.home.lists.map(\.isGone) == [false, true])
        #expect(all.home.lists.first?.bookIDs == ["2"])
        await ask(all, after: 60)
        #expect(all.lists.calls.isEmpty)
    }

    @Test func aListOfAnotherLibraryWaitsForIt() async {
        let all = await open()
        all.home.choose(classics)
        await all.library.choose(Library(id: "b", name: "b", mediaType: "book"))
        await ask(all, after: 4000)
        #expect(all.home.list("c1") == nil && all.home.lists.first?.isGone == false && all.lists.calls.isEmpty)
    }

    @Test func resetTakesTheListsOffToo() async {
        let all = await open()
        all.home.choose(classics)
        all.home.layout[.discover] = false
        all.home.reset()
        #expect(all.home.layout == HomeLayout() && all.home.lists.isEmpty && all.again().lists.isEmpty)
    }

    @Test func anotherLibraryNeverShowsTheRowsOfTheFirst() async {
        let all = await open()
        #expect(!all.home.discover.isEmpty)
        await all.library.choose(Library(id: "other", name: "Other", mediaType: "book"))
        #expect(all.home.discover.isEmpty)
    }
}
