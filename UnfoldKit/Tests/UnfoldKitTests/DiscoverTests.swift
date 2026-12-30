import Foundation
import Testing
@testable import UnfoldKit

private func book(_ id: String, in series: String = "", isPlayable: Bool = true) -> BookSummary {
    BookSummary(id: id, title: "Title \(id)", author: "Ben Example", duration: 3600, seriesName: series, isPlayable: isPlayable)
}

private let done = MediaProgress(libraryItemId: nil, currentTime: 3600, duration: 3600, isFinished: true, lastUpdate: 0)
private let begun = MediaProgress(libraryItemId: nil, currentTime: 60, duration: 3600, isFinished: false, lastUpdate: 9)

/// Books of nothing begun yet.
struct DiscoverTests {
    private func pick(_ books: [BookSummary], _ places: [String: MediaProgress] = [:], upNext: Set<String> = [], day: String = "2026-12-25") -> [String] {
        DiscoverModel.pick(from: Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) }), shelves: Shelves(books: books, names: LibraryNames(), authors: []),
                           places: places, upNext: upNext, day: day).map(\.id)
    }

    private let three = [book("n1", in: "North #1"), book("n2", in: "North #2"), book("n3", in: "North #3"),
                         book("s1", in: "South #1"), book("s2", in: "South #2"), book("e1", in: "East #1"), book("e2", in: "East #2")]

    @Test func itHasOnlyFirstBooksOfWhatIsNew() {
        let all = three + [book("alone"), book("heard"), book("lost", isPlayable: false), book("half")]
        #expect(Set(pick(all, ["n1": done, "heard": done, "half": begun])) == ["s1", "e1", "alone"])
    }

    @Test func aBookInUpNextIsNotInIt() {
        #expect(pick(three, ["n1": done, "s1": done], upNext: ["n2", "e1"]).isEmpty)
    }

    /// A first book that was lost on the server must not hide the series.
    @Test func theFirstBookIsTheFirstThatPlays() {
        #expect(pick([book("a", in: "North #1", isPlayable: false), book("b", in: "North #2")]) == ["b"])
    }

    @Test func thePicksStayForADay() {
        let many = (0..<200).map { book("b\($0)") }
        let today = pick(many)
        #expect(today == pick(many.reversed()))
        #expect(today.prefix(12) != pick(many, day: "2026-12-26").prefix(12))
        // One that is begun goes, and the others stay in their order.
        #expect(pick(many, [today[3]: begun]) == today.filter { $0 != today[3] })
    }
}

/// They follow the library.
@MainActor
struct DiscoverModelTests {
    private func open() async -> (library: LibraryModel, discover: DiscoverModel) {
        let shelves = FakeShelves(FakeServer(TestClock()))
        for n in 1...3 { shelves.addBook("n\(n)", series: [("North", "\(n)")]) }
        for n in 1...3 { shelves.addBook("s\(n)", series: [("South", "\(n)")]) }
        let defaults = MemoryDefaults()
        let library = LibraryModel(api: shelves, defaults: defaults), browse = BrowseModel(library: library, api: FakeBrowseAPI(), defaults: defaults)
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "unfold-tests-\(UUID().uuidString)"))
        store.claim(for: "u1")
        let discover = DiscoverModel(library: library, browse: browse, upNext: UpNextModel(api: shelves, library: library, store: store, defaults: defaults))
        await library.load()
        await discover.settled()
        return (library, discover)
    }

    private func place(_ id: String, _ time: Double, finished: Bool = false) -> MediaProgress {
        MediaProgress(libraryItemId: id, currentTime: time, duration: 100, isFinished: finished, lastUpdate: 1)
    }

    @Test func aSeriesThatWasBegunLeavesIt() async {
        let (library, discover) = await open()
        #expect(Set(discover.books.map(\.id)) == ["n1", "s1"])
        library.note(place("s1", 100, finished: true))
        await discover.settled()
        #expect(discover.books.map(\.id) == ["n1"])
    }

    /// The library hears of the place every 15 seconds.
    @Test func aBookThatPlaysOnChangesNothing() async {
        let (library, _) = await open()
        library.note(place("n1", 10))
        let turns = library.turns
        for time in stride(from: 15.0, to: 90, by: 15) { library.note(place("n1", time)) }
        #expect(library.turns == turns)
        library.note(place("n1", 100, finished: true))
        #expect(library.turns == turns + 1)
    }

    @Test func anotherLibraryNeverShowsThoseOfTheFirst() async {
        let (library, discover) = await open()
        #expect(!discover.books.isEmpty)
        await library.choose(Library(id: "other", name: "Other", mediaType: "book"))
        #expect(discover.books.isEmpty)
    }
}
