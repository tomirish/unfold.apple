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
        layout[.thisWeek] = true
        layout.move(from: [7], to: 1)
        #expect(HomeLayout(kept: layout.kept) == layout)
    }

    /// Kept by another version of Unfold: one row it doesn't know, one twice, and some it never heard of.
    @Test func aStrangeListStillHasEveryRowOnce() {
        let layout = HomeLayout(kept: ["-discover", "somethingNew", "upNext", "-upNext", "-continueListening"])
        #expect(layout.rows == [.discover, .upNext, .continueListening, .continueSeries, .recentlyAdded, .listenAgain, .downloaded, .thisWeek])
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
    }

    private func open() async -> Home {
        let shelves = FakeShelves(FakeServer(TestClock()))
        for n in 1...3 { shelves.addBook("n\(n)", series: [("North", "\(n)")]) }
        for n in 1...3 { shelves.addBook("s\(n)", series: [("South", "\(n)")]) }
        let defaults = UserDefaults(suiteName: "unfold-tests-\(UUID().uuidString)")!
        let library = LibraryModel(api: shelves, defaults: defaults), browse = BrowseModel(library: library, api: FakeBrowseAPI(), defaults: defaults)
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "unfold-tests-\(UUID().uuidString)"))
        let upNext = UpNextModel(api: shelves, library: library, store: store, defaults: defaults)
        let home = HomeModel(library: library, browse: browse, upNext: upNext, defaults: defaults)
        await library.load()
        await home.settled()
        return Home(shelves: shelves, library: library, browse: browse, upNext: upNext, home: home, defaults: defaults)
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
        let again = HomeModel(library: all.library, browse: all.browse, upNext: all.upNext, defaults: all.defaults)
        #expect(again.layout == all.home.layout && again.rows.first == .listenAgain)
    }

    @Test func anotherLibraryNeverShowsTheRowsOfTheFirst() async {
        let all = await open()
        #expect(!all.home.discover.isEmpty)
        await all.library.choose(Library(id: "other", name: "Other", mediaType: "book"))
        #expect(all.home.discover.isEmpty)
    }
}
