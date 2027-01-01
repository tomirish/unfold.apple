import Foundation
import Testing
@testable import UnfoldKit

private func book(_ id: String, _ title: String, by author: String = "Ada Example", read narrator: String = "", in series: String = "",
                  hasCover: Bool = true, isPlayable: Bool = true) -> BookSummary {
    BookSummary(id: id, title: title, author: author, duration: 3600, seriesName: series, narrator: narrator, hasCover: hasCover,
                isPlayable: isPlayable)
}

private func shelves(_ books: [BookSummary], _ names: LibraryNames = LibraryNames(), authors: [Author] = []) -> Shelves {
    Shelves(books: books, names: names, authors: authors)
}

private func place(_ time: Double, finished: Bool = false, at lastUpdate: Double = 0) -> MediaProgress {
    MediaProgress(libraryItemId: nil, currentTime: time, duration: 3600, isFinished: finished, lastUpdate: lastUpdate)
}

struct LibraryNamesTests {
    @Test(arguments: [
        ("Ada Example, Ben Example", ["Ada Example", "Ben Example"]),
        ("Cy Example, Jr., Ada Example", ["Cy Example, Jr.", "Ada Example"]),
        ("Ada Example", ["Ada Example"]),
        ("Ada Example, Ada Example", ["Ada Example"]),
        ("", []),
        ("New Person, Cy Example, Jr.", ["New Person", "Cy Example, Jr."]),
    ])
    func aNameWithACommaStaysWhole(line: String, names: [String]) {
        #expect(LibraryNames.split(line, known: ["Ada Example", "Cy Example, Jr."]) == names)
    }

    @Test(arguments: [
        ("", nil),
        ("Zoë Reader", "Read by Zoë Reader"),
        ("Zoë Reader, Al Voice", "Read by Zoë Reader, Al Voice"),
        ("Cy Reader, Jr., Al Voice", "Read by Cy Reader, Jr., Al Voice"),
        ("Zoë Reader, Al Voice, Bo Voice", "Read by Zoë Reader and 2 others"),
        ("Cy Reader, Jr., Al Voice, Bo Voice, Di Voice", "Read by Cy Reader, Jr. and 3 others"),
    ])
    func manyNarratorsAreShortened(line: String, shown: String?) {
        #expect(LibraryNames.readBy(line, known: ["Cy Reader, Jr."]) == shown)
    }

    @Test(arguments: [
        ("Lanterns #1", ["Lanterns|1"]),
        ("Lanterns", ["Lanterns|"]),
        ("Lanterns #1.5, The Far Shore #2", ["Lanterns|1.5", "The Far Shore|2"]),
        ("Lanterns, The Far Shore #2", ["Lanterns|", "The Far Shore|2"]),
        ("Lanterns #1, The Far Shore", ["Lanterns|1", "The Far Shore|"]),
        ("Salt, Iron and Glass #3", ["Salt, Iron and Glass|3"]),
        ("Lanterns #1, 2", ["Lanterns|1, 2"]),
        ("Lanterns #1, 2, The Far Shore #1-3", ["Lanterns|1, 2", "The Far Shore|1-3"]),
        ("Lanterns #Prequel", ["Lanterns|Prequel"]),
        ("House #9", ["House #9|"]),
        ("House #9 #2", ["House #9|2"]),
        ("Lanterns #1, 1984", ["Lanterns|1", "1984|"]),
        ("Brand New #4", ["Brand New|4"]),
        ("", []),
    ])
    func eachSeriesHasItsNumber(line: String, series: [String]) {
        let known: Set = ["Lanterns", "The Far Shore", "Salt, Iron and Glass", "House #9", "1984"]
        #expect(LibraryNames.splitSeries(line, known: known).map { "\($0.name)|\($0.number ?? "")" } == series)
    }
}

struct ShelvesTests {
    @Test func aSeriesIsInTheOrderOfItsNumbers() throws {
        let numbers = ["10", "2", "", "1-3", "0.5", "Prequel", "1"]
        let books = numbers.enumerated().map { book("\($0)", "Book \($0)", in: "Lanterns" + ($1.isEmpty ? "" : " #\($1)")) }
        let series = try #require(shelves(books).series.first)
        #expect(series.entries.map(\.number) == ["0.5", "1", "1-3", "2", "10", nil, "Prequel"])
        #expect(series.count == 7)
    }

    @Test func aPersonsBooksAreGroupedBySeries() throws {
        let all = shelves([
            book("1", "Oil", in: "Lanterns #2"), book("2", "Wick", in: "Lanterns #1, Everything #7"),
            book("3", "Zinc"), book("4", "Alone", in: "Single #4"), book("5", "Tide", by: "Ben Example, Ada Example", in: "Shore #1"),
            book("6", "Ebb", in: "Shore #2"),
        ])
        #expect(all.authors.map(\.name) == ["Ada Example", "Ben Example"])
        let ada = all.authors[0]
        #expect(ada.groups.map(\.series) == ["Lanterns", "Shore", nil])
        #expect(ada.groups.map { $0.entries.map(\.id) } == [["2", "1"], ["5", "6"], ["4", "3"]])
        // One alone keeps the name and number of its series.
        #expect(ada.groups[2].entries[0].series == "Single" && ada.groups[2].entries[0].number == "4")
        #expect(ada.count == 6)
        #expect(all.authors[1].entries.map(\.id) == ["5"])
    }

    @Test func threeCoversFromDifferentSeriesStandForAPerson() {
        let books = [book("1", "A", in: "Lanterns #1", hasCover: false), book("2", "B", in: "Lanterns #2"), book("3", "C", in: "Lanterns #3"),
                     book("4", "D", in: "Shore #1"), book("5", "E", in: "Shore #2"), book("6", "F")]
        #expect(shelves(books).authors[0].covers.map(\.id) == ["2", "4", "6"])
        #expect(shelves(Array(books.prefix(3))).authors[0].covers.map(\.id) == ["2", "3"])
    }

    @Test func onlyAnAuthorWithAPhotoHasOneToAskFor() {
        let all = shelves([book("1", "A", by: "Ada Example, Ben Example", read: "Ada Example")],
                          authors: [Author(id: "a1", name: "Ada Example", hasPhoto: true), Author(id: "b1", name: "Ben Example", hasPhoto: false)])
        #expect(all.authors.map(\.photoID) == ["a1", nil])
        #expect(all.narrators.map(\.photoID) == [nil])
    }

    /// A library bigger than most, as the screens go through it.
    @Test func aBigLibraryIsWorkedOutQuickly() {
        let books = (0..<3000).map { book("\($0)", "The \($0 * 7919 % 3000) Lantern Makers", by: "Author \($0 % 700)", read: "Reader \($0 % 900), Jr., Reader \($0 % 7)",
                                          in: "Series \($0 % 500) #\($0 / 500)") }
        let names = LibraryNames(narrators: Set((0..<900).map { "Reader \($0), Jr." }))
        // Processor time of this thread, less than half of it in a release build. The best of a few: a busy Mac
        // makes the same work take up to three times as long.
        var took = Double.infinity
        for _ in 0..<5 where took >= 0.3 {
            let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let all = shelves(books, names)
            _ = LibrarySearch(books: books, shelves: all)
            took = min(took, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began) / 1e9)
            #expect(all.series.count == 500 && all.authors.count == 700 && all.narrators.count == 907)
        }
        #expect(took < 0.3)
    }
}

struct NextInSeriesTests {
    private let series = shelves([
        book("1", "One", in: "Lanterns #1"), book("2", "Two", in: "Lanterns #2"), book("2b", "Two Again", in: "Lanterns #2"),
        book("3", "Three", in: "Lanterns #3", isPlayable: false), book("4", "Four", in: "Lanterns #4"),
    ]).series[0]

    private func next(_ places: [String: MediaProgress]) -> String? {
        switch series.next(in: places) {
        case .start(let book): "start \(book.id)"
        case .carryOn(let book): "carry on \(book.id)"
        case .again(let book): "again \(book.id)"
        case nil: nil
        }
    }

    @Test func itStartsWithTheFirst() {
        #expect(next([:]) == "start 1")
        #expect(next(["1": place(0)]) == "start 1")
    }

    @Test func itGoesOnWithTheOneHeardLast() {
        #expect(next(["1": place(0, finished: true, at: 1), "2": place(60, at: 2)]) == "carry on 2")
        // One left halfway long ago does not call the listener back.
        #expect(next(["1": place(60, at: 1), "2": place(0, finished: true, at: 2)]) == "carry on 4")
    }

    @Test func afterAFinishedBookComesTheNextThatCanPlay() {
        #expect(next(["1": place(0, finished: true, at: 1)]) == "carry on 2")
        #expect(next(["2": place(0, finished: true, at: 1)]) == "carry on 4")
    }

    @Test func booksMarkedFinishedTogetherCountInTheirOrder() {
        #expect(next(["1": place(0, finished: true, at: 5), "2": place(0, finished: true, at: 5)]) == "carry on 4")
    }

    @Test func aBookLeftOutBeforeComesAfterTheEnd() {
        #expect(next(["2": place(0, finished: true, at: 1), "4": place(0, finished: true, at: 2)]) == "carry on 1")
    }

    @Test func withAllHeardItOffersTheFirstAgain() {
        let all = ["1": place(0, finished: true, at: 1), "2": place(0, finished: true, at: 2), "4": place(0, finished: true, at: 3)]
        #expect(next(all) == "again 1")
    }

    @Test func aSeriesWithoutNumbersGoesByTitle() {
        let plain = shelves([book("b", "Beta", in: "Plain"), book("a", "Alpha", in: "Plain")]).series[0]
        #expect(plain.next(in: ["a": place(0, finished: true, at: 1)]) == .carryOn(plain.entries[1].book))
    }

    @Test func nothingToPlayHasNoButton() {
        let lost = shelves([book("1", "One", in: "Lost #1", isPlayable: false)]).series[0]
        #expect(lost.next(in: ["1": place(60, at: 1)]) == nil)
    }
}

/// The words of the line that plays the next book of a series, and what a tap on it does.
struct NextLineTests {
    private let one = shelves([book("1", "One", in: "Lanterns #1")]).series[0].entries[0].book
    private func line(_ next: UnfoldKit.Shelf.Next, _ place: MediaProgress? = nil, speed: Double = 1, isPlaying: Bool = false) -> [String] {
        let line = NextLine(next, place: place, speed: speed, isPlaying: isPlaying)
        return ["\(line.word): \(line.title)", line.time ?? "", line.spoken, "\(line.tap)"]
    }

    @Test func itSaysWhichBookAndWhatATapDoes() {
        let whole = DurationText.length(one.duration), spoken = DurationText.spoken(one.duration)
        #expect(line(.start(one)) == ["Start: One", whole, "Play One, the start of the series, \(spoken) left", "play"])
        #expect(line(.carryOn(one)) == ["Next: One", whole, "Play One, next in the series, \(spoken) left", "play"])
        let left = one.duration - 600
        #expect(line(.carryOn(one), place(600)) == ["Resume: One", "\(DurationText.length(left)) left",
                                                    "Resume One, \(DurationText.spoken(left)) left", "play"])
        #expect(line(.carryOn(one), place(600), speed: 2)[1...2] == ["\(DurationText.length(left / 2)) left",
                                                                     "Resume One, \(DurationText.spoken(left / 2)) left"])
        #expect(line(.again(one), place(0, finished: true)) == ["Listen Again: One", "From the beginning",
                                                               "Listen to the series again, from the beginning of One", "askFirst"])
    }

    /// Opened and left at its very start, a book is still the next one.
    @Test func aBookNotBegunIsNext() {
        #expect(line(.carryOn(one), place(0))[0...1] == ["Next: One", DurationText.length(one.duration)])
    }

    @Test func theBookThatPlaysIsPaused() {
        let left = one.duration - 600
        #expect(line(.carryOn(one), place(600), isPlaying: true) == ["Now Playing: One", "\(DurationText.length(left)) left",
                                                                    "Pause One, \(DurationText.spoken(left)) left", "pause"])
        // Played again it still counts as finished at first, and must not ask.
        #expect(line(.again(one), place(0, finished: true), isPlaying: true).last == "pause")
    }
}

struct LibrarySearchTests {
    private let search: LibrarySearch = {
        let books = [
            book("1", "The Lantern Maker", by: "Ada Example", read: "R.C. Reader", in: "Lanterns #1"),
            book("2", "Lantern Light", by: "Ada Example", read: "Zoë Reader", in: "Lanterns #2"),
            book("4", "Asalto", by: "Ben O'Example"),
            book("3", "Salt", by: "Ben O'Example", read: "R.C. Reader"),
        ]
        return LibrarySearch(books: books, shelves: shelves(books))
    }()

    @Test func itLooksInEverythingAtOnce() {
        let found = search.find("lantern")
        #expect(found.books.map(\.id) == ["2", "1"])
        #expect(found.series.map(\.name) == ["Lanterns"])
        #expect(found.authors.isEmpty && found.narrators.isEmpty)
    }

    @Test func anAuthorComesWithTheirSeriesAndBooks() {
        let found = search.find("ada")
        #expect(found.authors.map(\.name) == ["Ada Example"] && found.series.map(\.name) == ["Lanterns"] && found.books.map(\.id) == ["1", "2"])
        #expect(search.find("light ada").books.map(\.id) == ["2"])
        #expect(search.find("ada salt").isEmpty)
    }

    /// What has the name itself comes first, and nothing twice.
    @Test func theirBooksComeAfterThoseWithTheName() {
        let books = [book("1", "Wick", by: "Lantern Smith"), book("2", "Lantern Light", by: "Lantern Smith"), book("3", "A Lantern")]
        let found = LibrarySearch(books: books, shelves: shelves(books)).find("lantern")
        #expect(found.authors.map(\.name) == ["Lantern Smith"] && found.books.map(\.id) == ["2", "3", "1"])
    }

    /// Letters inside a name, or one or two of them, don't mean the author; a narrator's name brings only them.
    @Test func onlyAnAuthorWhoWasMeantBringsBooks() {
        #expect(search.find("xample").authors.count == 2 && search.find("xample").books.isEmpty)
        #expect(search.find("ad").authors.count == 1 && search.find("ad").books.isEmpty)
        #expect(search.find("rc reader").books.isEmpty)
    }

    @Test(arguments: [("rc reader", "R.C. Reader"), ("R.C.", "R.C. Reader"), ("ZOE", "Zoë Reader")])
    func signsAccentsAndCapitalsDoNotMatter(query: String, narrator: String) {
        #expect(search.find(query).narrators.map(\.name) == [narrator])
    }

    @Test func aNameThatBeginsWithItComesBeforeOneThatHoldsIt() {
        #expect(search.find("salt").books.map(\.id) == ["3", "4"])
        #expect(search.find("oexample").authors.map(\.name) == ["Ben O'Example"])
    }

    @Test(arguments: ["", "  ", "...", "nowhere"]) func nothingIsFoundForNothing(query: String) {
        #expect(search.find(query).isEmpty)
    }
}

final class FakeBrowseAPI: BrowseAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var failing = false
    private var log: [String] = []

    var calls: [String] { lock.withLock { log } }
    var fails: Bool {
        get { lock.withLock { failing } }
        set { lock.withLock { failing = newValue } }
    }

    private func note(_ call: String) throws {
        lock.withLock { log.append(call) }
        if fails { throw ABSError.offline }
    }

    func names(in libraryID: String) async throws -> LibraryNames {
        try note("names \(libraryID)")
        return LibraryNames(authors: ["Ursula K. Le Guin"], narrators: ["Cy Reader, Jr."])
    }
    func authors(in libraryID: String) async throws -> [Author] {
        try note("authors \(libraryID)")
        return [Author(id: "f1", name: "Frank Herbert", hasPhoto: true)]
    }
    func playlists(in libraryID: String) async throws -> [Playlist] {
        try note("playlists \(libraryID)")
        return [Playlist(id: "p1", name: "Up Next", description: Playlist.mark, createdAt: 0, bookIDs: ["1"], books: []),
                Playlist(id: "p2", name: "Rainy Days", description: nil, createdAt: 0, bookIDs: ["3", "gone", "1"], books: [])]
    }
    func collections(in libraryID: String) async throws -> [Playlist] {
        try note("collections \(libraryID)")
        return [Playlist(id: "c1", name: "Classics", description: nil, createdAt: 0, bookIDs: ["2"], books: [])]
    }
    func ebooks(in libraryID: String) async throws -> Set<String> {
        try note("ebooks \(libraryID)")
        return ["3", "1", "gone"]
    }
    func bookmarks() async throws -> [Bookmark] {
        try note("bookmarks")
        return [Bookmark(libraryItemId: "1", time: 10, title: "Old", createdAt: 1), Bookmark(libraryItemId: "2", time: 20, title: "Middle", createdAt: 2),
                Bookmark(libraryItemId: "1", time: 5, title: "New", createdAt: 3), Bookmark(libraryItemId: "gone", time: 1, title: "Lost", createdAt: 9),
                Bookmark(libraryItemId: "3", time: 7, title: "Undated")]
    }
}

@MainActor
struct BrowseModelTests {
    private let defaults = MemoryDefaults()
    private let server = FakeLibraryAPI()
    private let api = FakeBrowseAPI()

    private func models() -> (LibraryModel, BrowseModel) {
        let library = LibraryModel(api: server, defaults: defaults)
        return (library, BrowseModel(library: library, api: api, defaults: defaults))
    }

    private func fail(_ library: LibraryModel) async {
        server.fail("libraries", with: ABSError.offline)
        await library.load()
    }

    @Test func theShelvesFollowTheBooksWithNoRequestOfTheirOwn() async {
        let (library, browse) = models()
        #expect(browse.authors.isEmpty)
        await library.load()
        await browse.settled()
        #expect(browse.authors.map(\.name) == ["Frank Herbert", "Jane Austen", "Ursula K. Le Guin"])
        #expect(api.calls.isEmpty)
        await library.choose(library.libraries[1])
        await browse.settled()
        #expect(browse.authors.map(\.name) == ["Ben Example"])
    }

    @Test func photosComeWithOneRequestForAllAuthors() async {
        let (library, browse) = models()
        await library.load()
        await browse.settled()
        await browse.load()
        await browse.settled()
        #expect(browse.shelf("author Frank Herbert")?.photoID == "f1")
        #expect(browse.shelf("author Jane Austen")?.photoID == nil)
        #expect(Set(api.calls) == ["names a", "authors a"] && api.calls.count == 2)
        api.fails = true
        await browse.load()
        await browse.settled()
        #expect(browse.shelf("author Frank Herbert")?.photoID == "f1")
    }

    /// The server's names tell where one ends, but only those of the library on the screen.
    @Test func aRowSaysWhoReadsTheBook() async {
        let (library, browse) = models()
        await library.load()
        let two = book("1", "Wick", read: "Cy Reader, Jr., Al Voice")
        #expect(browse.readBy(two) == "Read by Cy Reader and 2 others")
        await browse.load()
        #expect(browse.readBy(two) == "Read by Cy Reader, Jr., Al Voice")
        #expect(browse.readBy(book("2", "Oil")) == nil)
        await library.choose(library.libraries[1])
        #expect(browse.readBy(two) == "Read by Cy Reader and 2 others")
    }

    @Test func mostBooksComeFirstUntilAToZIsChosen() async {
        let (library, browse) = models()
        await fail(library)
        await browse.settled()
        browse.downloaded = [book("1", "A", by: "Ada Example"), book("2", "B", by: "Cy Example"), book("3", "C", by: "Cy Example"),
                             book("4", "D", by: "Ben Example")]
        await browse.settled()
        #expect(browse.authors.map(\.name) == ["Cy Example", "Ada Example", "Ben Example"])
        browse.order = .name
        #expect(browse.authors.map(\.name) == ["Ada Example", "Ben Example", "Cy Example"])
        #expect(BrowseModel(library: library, api: api, defaults: defaults).order == .name)
    }

    @Test func withNoConnectionTheDownloadsAreBrowsed() async {
        let (library, browse) = models()
        browse.downloaded = [book("1", "Wick", read: "Zoë Reader", in: "Lanterns #1")]
        #expect(!browse.showsDownloadsOnly && browse.series.isEmpty)
        await fail(library)
        await browse.settled()
        #expect(browse.showsDownloadsOnly)
        #expect(browse.series.map(\.name) == ["Lanterns"] && browse.narrators.map(\.name) == ["Zoë Reader"])
        browse.query = "wick"
        await browse.settled()
        #expect(browse.finds.books.map(\.id) == ["1"])
        #expect(browse.lists == nil)
    }

    /// In the car and on the phone the same. With no connection those on the device, the last downloaded first.
    @Test func newIsWhatWasAddedLast() async {
        let (library, browse) = models()
        #expect(browse.newest.isEmpty)
        await fail(library)
        browse.downloaded = (1...60).map { BookSummary(id: "\($0)", title: "Book \($0)", author: "", duration: 10, addedAt: Double($0 % 60)) }
        await browse.settled()
        #expect(browse.newest.map(\.id) == (10...59).reversed().map(String.init))
    }

    @Test func theListsAreTheirBooksInOrderWithoutUpNext() async {
        let (library, browse) = models()
        await library.load()
        await browse.settled()
        #expect(browse.lists == nil)
        await browse.loadLists()
        #expect(browse.lists?.map(\.name) == ["Rainy Days", "Classics"])
        #expect(browse.lists?.map(\.kind) == [.playlist, .collection])
        #expect(browse.lists?.first?.books.map(\.id) == ["3", "1"])
    }

    @Test func listsThatCannotLoadStayAndSayWhy() async {
        let (library, browse) = models()
        await library.load()
        await browse.settled()
        await browse.loadLists()
        api.fails = true
        await browse.loadLists()
        #expect(browse.listsError == .offline && browse.lists?.count == 2)
        await library.choose(library.libraries[1])
        await browse.settled()
        #expect(browse.lists == nil)
    }

    /// In the order of the books. One that is no longer in the library, or not yet, is passed over.
    @Test func theEbooksAreTheBooksWithSomethingToRead() async {
        let (library, browse) = models()
        await browse.loadEbooks()
        #expect(api.calls.isEmpty && browse.ebooks == nil)
        await library.load()
        #expect(browse.ebooks == nil && !browse.areEbooksUpToDate)
        await browse.loadEbooks()
        #expect(browse.ebooks?.map(\.id) == library.books.map(\.id).filter { ["1", "3"].contains($0) } && browse.ebooks?.count == 2)
        #expect(api.calls == ["ebooks a"] && browse.areEbooksUpToDate)
        // Loaded again with the same books there is nothing to ask.
        await library.load()
        #expect(browse.areEbooksUpToDate)
        await library.choose(library.libraries[1])
        #expect(browse.ebooks == nil && !browse.areEbooksUpToDate)
    }

    @Test func ebooksThatCannotLoadStayAndSayWhy() async {
        let (library, browse) = models()
        await library.load()
        api.fails = true
        await browse.loadEbooks()
        #expect(browse.ebooks == nil && browse.ebooksError == .offline)
        api.fails = false
        await browse.loadEbooks()
        #expect(browse.ebooks?.count == 2 && browse.ebooksError == nil)
        api.fails = true
        await browse.loadEbooks()
        #expect(browse.ebooks?.count == 2 && browse.ebooksError == .offline)
    }

    /// Those on the device, by title: what comes with a download is known here.
    @Test func withNoConnectionTheEbooksAreThoseDownloaded() async {
        let (library, browse) = models()
        await fail(library)
        func saved(_ id: String, _ title: String, _ extras: [BookFile]?) -> BookSummary {
            DownloadedBook(id: id, title: title, author: "", duration: 60, chapters: [], files: [], downloadedAt: Date(), extras: extras).summary
        }
        let map = BookFile(id: "7", name: "Map.pdf", format: .pdf, size: 1), text = BookFile(id: "8", name: "Book.epub", format: .epub, size: 1)
        browse.downloaded = [saved("w", "Wick", [map]), saved("o", "Oil", []), saved("l", "Lantern", [text, map]), saved("old", "Ash", nil)]
        #expect(browse.ebooks?.map(\.id) == ["l", "w"])
        await browse.loadEbooks()
        #expect(api.calls.isEmpty && browse.ebooksError == nil)
    }

    @Test func whatWasThereStaysWhileTheNewIsWorkedOut() async {
        let (library, browse) = models()
        await library.load()
        #expect(browse.isWorking == browse.authors.isEmpty)
        await browse.settled()
        #expect(!browse.isWorking && browse.authors.count == 3)
        // The photos arrive: a new state, and until it is ready the old one.
        await browse.load()
        #expect(browse.authors.count == 3 && browse.shelf("author Frank Herbert")?.photoID == nil)
        await browse.settled()
        #expect(browse.shelf("author Frank Herbert")?.photoID == "f1")
        // Another library's shelves are never shown for this one.
        await library.choose(library.libraries[1])
        // The new ones may be ready by now.
        #expect(!browse.authors.map(\.name).contains("Frank Herbert"))
        await browse.settled()
        #expect(browse.authors.map(\.name) == ["Ben Example"])
    }

    /// The library is known a moment before its books: what was worked out of none says nothing of them.
    @Test func booksThatJustCameAreStillBeingWorkedOut() async {
        let (library, browse) = models()
        server.fail("books", with: ABSError.server(500))
        await library.load()
        await browse.settled()
        #expect(library.books.isEmpty && !browse.isWorking)
        server.fail("books", with: nil)
        await library.load()
        #expect(browse.isWorking == browse.authors.isEmpty)
        await browse.settled()
        #expect(!browse.isWorking && browse.authors.count == 3)
    }

    /// 3000 books: the screen's own thread only hands them over.
    @Test func theScreenIsNotHeldUp() async {
        let (library, browse) = models()
        await fail(library)
        let books = (0..<3000).map { book("\($0)", "The \($0 * 7919 % 3000) Lantern Makers", by: "Author \($0 % 700)", read: "Reader \($0 % 900)",
                                                  in: "Series \($0 % 500) #\($0 / 500)") }
        var longest = 0.0
        func step(_ work: () -> Void) {
            let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            work()
            longest = max(longest, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began) / 1e9)
        }
        step {
            browse.downloaded = books
            browse.follow()
        }
        while browse.series.count < 500 {
            step { _ = (browse.series.count, browse.narrators.count) }
            await Task.yield()
        }
        for letters in ["l", "la", "lan", "author 5"] {
            step { browse.query = letters }
            await browse.settled()
            step { _ = (browse.finds.books.count, browse.series.count, browse.shelf("series Series 7")) }
        }
        #expect(browse.series.count == 500 && browse.finds.authors.count == 214)
        #expect(longest < 0.02)
    }

    @Test func theNewestSearchWins() async {
        let (library, browse) = models()
        await library.load()
        await browse.settled()
        for letters in ["f", "fr", "frank", "jane"] { browse.query = letters }
        await browse.settled()
        #expect(browse.finds.authors.map(\.name) == ["Jane Austen"])
        browse.query = ""
        #expect(browse.finds.isEmpty)
    }

    /// The screen says that nothing was found only once it was looked for.
    @Test func aSearchUnderWayIsNoAnswer() async {
        let (library, browse) = models()
        await library.load()
        await browse.settled()
        browse.query = "nowhere"
        #expect(browse.isLooking && browse.finds.isEmpty)
        await browse.settled()
        #expect(!browse.isLooking && browse.finds.isEmpty)
        browse.query = " "
        await browse.settled()
        browse.query = ""
        #expect(!browse.isLooking)
    }

    @Test func aListGoesOnWithItsFirstBookNotHeardOut() {
        let list = BookList(kind: .playlist, id: "l", name: "L", books: [book("1", "A"), book("2", "B", isPlayable: false), book("3", "C"), book("4", "D")])
        let done = place(0, finished: true)
        #expect(list.next(in: [:])?.id == "1")
        #expect(list.next(in: ["1": done, "3": place(9)])?.id == "3")
        #expect(list.next(in: ["1": done, "3": done, "4": done])?.id == "1")
        #expect(BookList(kind: .playlist, id: "l", name: "L", books: []).next(in: [:]) == nil)
    }

    @Test func allBookmarksComeByBookTheNewestFirst() async {
        let (library, browse) = models()
        await library.load()
        await browse.settled()
        #expect(browse.bookmarks == nil)
        await browse.loadBookmarks()
        #expect(api.calls == ["bookmarks"])
        #expect(browse.bookmarks?.map(\.book.id) == ["1", "2", "3"])
        #expect(browse.bookmarks?.first?.bookmarks.map(\.title) == ["New", "Old"])
        api.fails = true
        await browse.loadBookmarks()
        #expect(browse.bookmarksError == .offline && browse.bookmarks?.count == 3)
    }
}

/// What the server's two filters for ebooks answer.
struct EbookFilterTests {
    private func ids(ebook: [String], supplementary: [String]) async throws -> Set<String> {
        let net = FakeTransport { request in
            let filter = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "filter" }?.value
            let rows: [String]
            switch filter {
            case "ebooks.\(Data("ebook".utf8).base64EncodedString())": rows = ebook
            case "ebooks.\(Data("supplementary".utf8).base64EncodedString())": rows = supplementary
            default: return HTTPResponse(status: 404, body: Data())
            }
            return HTTPResponse(status: 200, body: Data(#"{"results":[\#(rows.joined(separator: ","))],"total":\#(rows.count)}"#.utf8))
        }
        let found = try await ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
                                        transport: net).ebooks(in: "lib")
        #expect(net.requests.map { $0.url?.path() } == ["/api/libraries/lib/items", "/api/libraries/lib/items"])
        return found
    }

    private func own(_ id: String) -> String { #"{"id":"\#(id)","media":{"metadata":{},"ebookFormat":"epub"}}"# }
    private func heard(_ id: String) -> String { #"{"id":"\#(id)","media":{"metadata":{}}}"# }

    @Test func bothAreJoinedAndABookInBothCountsOnce() async throws {
        #expect(try await ids(ebook: [own("1"), own("2")], supplementary: [heard("3"), own("2")]) == ["1", "2", "3"])
    }

    @Test func eitherOneMayBeEmpty() async throws {
        #expect(try await ids(ebook: [], supplementary: [heard("3")]) == ["3"])
        #expect(try await ids(ebook: [own("1")], supplementary: []) == ["1"])
        #expect(try await ids(ebook: [], supplementary: []).isEmpty)
    }

    /// It answers with every book it has, as if nothing was asked.
    @Test func aServerWithoutTheFilterDoesNotMakeEveryBookAnEbook() async throws {
        let all = [own("1"), heard("2"), heard("3")]
        #expect(try await ids(ebook: all, supplementary: all) == ["1"])
    }

    @Test func anOddRowDoesNotHideTheOthers() async throws {
        #expect(try await ids(ebook: [#"{"id":4}"#, own("1")], supplementary: []) == ["1"])
    }
}

@MainActor
struct PlayABookmarkTests {
    private let rig = PlayerRig()

    @Test func anotherBookOpensAndGoesToTheMark() async {
        let player = rig.player()
        await player.play(Bookmark(libraryItemId: "b2", time: 90, title: "Here"))
        #expect(player.session?.libraryItemId == "b2" && player.isPlaying && player.elapsed == 90)
        await player.pause()
        await player.play(Bookmark(libraryItemId: "b2", time: 12, title: "There"))
        #expect(player.isPlaying && player.elapsed == 12)
    }
}

/// What the Books page does each time it is drawn, on the screen's own thread.
@MainActor
struct BooksPageTests {
    private let model = LibraryModel(api: FakeLibraryAPI(), defaults: MemoryDefaults())

    @Test(arguments: [(600, 0.03), (3000, 0.1)]) func aBigLibraryIsArrangedQuickly(count: Int, limit: Double) {
        let books = (0..<count).map { book("\($0)", "The \($0 * 7919 % count) Lantern Makers", by: "Author \($0 * 31 % 700)") }
        var longest = 0.0
        for sort in BookSort.allCases {
            for filter in ProgressFilter.allCases {
                (model.sort, model.filter) = (sort, filter)
                let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                _ = model.arranged(books)
                longest = max(longest, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began) / 1e9)
            }
        }
        #expect(longest < limit, "\(longest)")
    }

    /// Opened with no connection: the places of the downloads are on the device.
    @Test func offlineTheDownloadsKnowTheirPlaces() async {
        let server = FakeLibraryAPI()
        server.fail("libraries", with: ABSError.offline)
        let model = LibraryModel(api: server, defaults: MemoryDefaults())
        model.downloaded = [book("1", "A"), book("2", "B")]
        model.placeHere = { $0 == "1" ? place(600) : nil }
        await model.load()
        #expect(model.leftText(for: book("1", "A")) == hard("50 min left") && model.progress["2"] == nil)
        model.filter = .inProgress
        #expect(model.arranged([book("1", "A"), book("2", "B")]).map(\.id) == ["1"])
    }

    /// Opened with no connection there was no book to go on with, though it was on the device.
    @Test func offlineTheDownloadedBooksThatWereBegunCanBeGoneOnWith() async {
        let server = FakeLibraryAPI()
        server.fail("libraries", with: ABSError.offline)
        let model = LibraryModel(api: server, defaults: MemoryDefaults())
        func heard(_ id: String, at time: Double, isFinished: Bool = false, isHidden: Bool = false, to seconds: Double = 600) -> MediaProgress {
            MediaProgress(libraryItemId: id, currentTime: seconds, duration: 3600, isFinished: isFinished, lastUpdate: time, isHidden: isHidden)
        }
        let places = [heard("old", at: 1), heard("new", at: 3), heard("done", at: 4, isFinished: true), heard("away", at: 5, isHidden: true, to: 30)]
        model.placeHere = { id in places.first { $0.libraryItemId == id } }
        model.downloaded = ["old", "new", "done", "away", "fresh"].map { book($0, $0) }
        #expect(model.continueListening.isEmpty)
        await model.load()
        #expect(model.continueListening.map(\.id) == ["new", "old"])
        // One heard now comes first, and one whose download goes is no longer there to be heard.
        model.note(heard("fresh", at: 6))
        #expect(model.continueListening.map(\.id) == ["fresh", "new", "old"])
        model.downloaded.removeAll { $0.id == "new" }
        #expect(model.continueListening.map(\.id) == ["fresh", "old"])
        // Back in reach, what the server says counts.
        server.fail("libraries", with: nil)
        await model.load()
        #expect(!model.couldNotLoad && !model.continueListening.contains { $0.id == "fresh" })
    }

    /// The downloads that stand in for a library that can't load are filtered and sorted like it.
    @Test func otherBooksAreArrangedTheSameWay() {
        let books = [book("1", "Alpha", by: "Zoe"), book("2", "Beta", by: "Ada")]
        model.sort = .author
        #expect(model.arranged(books).map(\.id) == ["2", "1"])
        model.filter = .inProgress
        #expect(model.arranged(books).isEmpty)
    }
}

@MainActor
struct LengthSortTests {
    @Test func theShortestBookIsFirstAndAnUnknownLengthLast() {
        let defaults = MemoryDefaults()
        let model = LibraryModel(api: FakeLibraryAPI(), defaults: defaults)
        let books = [("1", "Long", 9000.0), ("2", "Unknown", 0), ("3", "Wick", 60), ("4", "Oil", 60), ("5", "Middle", 600)].map {
            BookSummary(id: $0.0, title: $0.1, author: "", duration: $0.2)
        }
        model.sort = .length
        #expect(model.arranged(books).map(\.id) == ["4", "3", "5", "1", "2"])
        #expect(LibraryModel(api: FakeLibraryAPI(), defaults: defaults).sort == .length)
        #expect(BookSort.allCases.map(\.title) == ["Title", "Author", "Recently Added", "Length"])
    }
}

struct BrowseRequestTests {
    private func client(_ answers: [String: String]) -> (ABSClient, FakeTransport) {
        let transport = FakeTransport { request in
            guard let body = answers[request.path] else { return HTTPResponse(status: 404, body: Data()) }
            return HTTPResponse(status: 200, body: Data(body.utf8))
        }
        let keeper = TokenKeeper(store: StubbornStore(Sample.credentials()), transport: transport)
        return (ABSClient(server: Sample.server, keeper: keeper, transport: transport), transport)
    }

    @Test func namesAuthorsAndCollectionsPassOverOddRows() async throws {
        let (client, _) = client([
            "/api/libraries/a/filterdata": #"{"authors":[{"id":"1","name":"Ada Example"},{"id":"2","name":null}],"series":[{"id":"3","name":"Lanterns"}],"narrators":["Zoë Reader",null],"genres":[]}"#,
            "/api/libraries/a/authors": #"{"authors":[{"id":"1","name":"Ada Example","imagePath":"/metadata/authors/1.jpg","numBooks":2},{"id":"2","name":"Ben Example","imagePath":null},{"id":null}]}"#,
            "/api/libraries/a/collections": #"{"results":[{"id":"c","name":"Classics","books":[{"id":"1","media":{"metadata":{}}},{"id":null},{"id":"2","media":{"metadata":{}}}]},{"name":"No id"}]}"#,
        ])
        #expect(try await client.names(in: "a") == LibraryNames(authors: ["Ada Example"], narrators: ["Zoë Reader"], series: ["Lanterns"]))
        #expect(try await client.authors(in: "a") == [Author(id: "1", name: "Ada Example", hasPhoto: true),
                                                      Author(id: "2", name: "Ben Example", hasPhoto: false)])
        #expect(try await client.collections(in: "a").map(\.bookIDs) == [["1", "2"]])
    }

    @Test func aPhotoIsAskedForWithTheTokenAndAWidth() async throws {
        let (client, transport) = client(["/api/authors/a1/image": "picture"])
        #expect(try await client.photo(ofAuthor: "a1", width: 400) == Data("picture".utf8))
        let request = try #require(transport.requests.last)
        #expect(request.url?.query() == "width=400")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
    }

    @Test func aBookInTheListSaysWhoReadsItAndWhatItLacks() throws {
        func summary(_ rest: String) throws -> BookSummary {
            let raw = #"{"id":"1","media":{"metadata":{"title":"Wick","narratorName":"Zoë Reader","seriesName":"Lanterns #1"},"duration":60\#(rest)"#
            return try JSONDecoder().decode(RawItem.self, from: Data(raw.utf8)).summary
        }
        let whole = try summary(#","coverPath":"/metadata/items/1/cover.jpg"},"isMissing":false,"isInvalid":false}"#)
        #expect(whole.narrator == "Zoë Reader" && whole.seriesName == "Lanterns #1" && whole.hasCover && whole.isPlayable)
        let lost = try summary(#","coverPath":null},"isMissing":true}"#)
        #expect(!lost.hasCover && !lost.isPlayable)
    }
}
