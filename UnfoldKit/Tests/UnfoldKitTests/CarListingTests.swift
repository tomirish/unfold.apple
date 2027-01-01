import Foundation
import Testing
@testable import UnfoldKit

struct CarListingTests {
    let books = [
        BookSummary(id: "3", title: "emma", author: "Jane Austen", duration: 60000),
        BookSummary(id: "1", title: "A Wizard of Earthsea", author: "Ursula K. Le Guin", duration: 25000),
        BookSummary(id: "2", title: "Dune", author: "Frank Herbert", duration: 75000),
        BookSummary(id: "4", title: "1984", author: "George Orwell", duration: 40000),
        BookSummary(id: "5", title: "Éclair Days", author: "Ana Example", duration: 100),
    ]

    private func facts(_ progress: [String: MediaProgress] = [:], here: Set<String> = [], isOffline: Bool = false) -> CarFacts {
        CarFacts(progress: progress, speed: { $0 == "2" ? 2 : 1 }, here: here, isOffline: isOffline)
    }

    private func place(_ time: Double, finished: Bool = false) -> MediaProgress {
        MediaProgress(libraryItemId: nil, currentTime: time, duration: nil, isFinished: finished)
    }

    @Test func groupsTheLibraryByFirstLetter() {
        let sections = CarListing.library(books, facts(), limit: 100, sectionLimit: 30)
        #expect(sections.map(\.header) == ["#", "A", "D", "E"])
        #expect(sections.last?.rows.map(\.id) == ["5", "3"])
        #expect(sections.first?.rows.first?.detail == "George Orwell")
    }

    @Test func cutsTheLibraryToWhatTheCarShows() {
        let sections = CarListing.library(books, facts(), limit: 2, sectionLimit: 30)
        #expect(sections.flatMap(\.rows).map(\.id) == ["4", "1"])
    }

    @Test func dropsHeadersWhenThereAreTooManyLetters() {
        let sections = CarListing.library(books, facts(), limit: 100, sectionLimit: 2)
        #expect(sections.count == 1 && sections[0].header == nil && sections[0].rows.count == 5)
    }

    @Test func aRowSaysWhatIsLeftOrWhoWroteIt() {
        let sections = CarListing.books(books, facts(["2": place(75000 - 600), "4": place(0, finished: true), "1": place(0)]), limit: 4)
        #expect(sections.map(\.header) == [nil])
        #expect(sections[0].rows.map(\.id) == ["3", "1", "2", "4"])
        #expect(sections[0].rows.map(\.detail) == ["Jane Austen", "Ursula K. Le Guin", hard("5 min left"), "Finished"])
        #expect(CarListing.books([], facts(), limit: 10).isEmpty)
    }

    /// Two long titles of a series can be cut to the same words in the car, so the number tells them apart.
    @Test func aBookOfASeriesSaysWhichOneItIs() {
        func shelf(_ kind: UnfoldKit.Shelf.Kind) -> UnfoldKit.Shelf {
            let entries = [UnfoldKit.Shelf.Entry(book: books[1], series: "Earthsea", number: "1"), UnfoldKit.Shelf.Entry(book: books[2], series: "Earthsea", number: "2"),
                           UnfoldKit.Shelf.Entry(book: books[3], series: nil, number: nil)]
            return UnfoldKit.Shelf(kind: kind, name: "Any", groups: [UnfoldKit.Shelf.Group(series: nil, entries: entries)], photoID: nil)
        }
        func details(_ kind: UnfoldKit.Shelf.Kind) -> [String] {
            CarListing.books(of: shelf(kind), facts(["2": place(75000 - 600)]), limit: 10).flatMap(\.rows).map(\.detail)
        }
        #expect(details(.series) == ["Book 1", "Book 2 · \(hard("5 min left"))", "George Orwell"])
        #expect(details(.author) == ["Earthsea · Book 1", "Book 2 · \(hard("5 min left"))", "George Orwell"])
        #expect(details(.narrator) == ["Ursula K. Le Guin", hard("5 min left"), "George Orwell"])
    }

    /// What has no sound is not for the car, in no list.
    @Test func whatCannotPlayIsNotInTheCar() {
        let silent = [BookSummary(id: "p", title: "Paper", author: "", duration: 0, isPlayable: false)]
        #expect(CarListing.books(silent, facts(), limit: 10).isEmpty)
        #expect(CarListing.library(silent, facts(), limit: 10, sectionLimit: 10).isEmpty)
    }

    /// Those the phone shows, in its order, after all books.
    @Test func theTilesAreThePhonesLists() {
        #expect(CarListing.tiles(ListLayout()) == [.books, .series, .authors, .downloads])
        let kept = ListLayout(kept: ["downloads", "ebooks", "new", "narrators", "-series", "bookmarks", "upNext", "lists", "authors"])
        #expect(CarListing.tiles(kept) == [.books, .downloads, .narrators, .lists, .authors])
    }

    @Test func newWithNoConnectionIsWhatIsHere() {
        #expect(CarListing.newest(books, facts(here: ["4"]), limit: 2).first?.rows.map(\.id) == ["3", "1"])
        #expect(CarListing.newest(books, facts(here: ["4", "2"], isOffline: true), limit: 10).first?.rows.map(\.id) == ["2", "4"])
    }

    /// By series and number, as on the phone, whatever was downloaded first.
    @Test func downloadsAreInTheOrderOfTheirSeries() {
        func saved(_ id: String, _ number: String?) -> DownloadedBook {
            DownloadedBook(id: id, title: "Part \(id)", author: "Ben Example", duration: 180, chapters: [],
                           files: [DownloadedBook.File(track: AudioTrack(index: 1, duration: 180), name: "track-1.mp3")], downloadedAt: Date(),
                           series: number.map { [SeriesPlace(id: "l", name: "Lanterns", number: $0)] })
        }
        let sections = CarListing.downloads([saved("alone", nil), saved("c", "10"), saved("a", "1"), saved("b", "2")], facts(["b": place(60)]), limit: 3)
        #expect(sections.map(\.header) == ["Downloads"])
        #expect(sections[0].rows.map(\.id) == ["a", "b", "c"] && sections[0].rows.map(\.detail) == ["Ben Example", hard("2 min left"), "Ben Example"])
        #expect(CarListing.downloads([], facts(), limit: 10).isEmpty)
    }

    /// A list that is being read is filled again only for other books, not for the time.
    @Test func aTimeThatWentOnIsNoOtherList() {
        func list(_ time: Double) -> [CarSection] { CarListing.books(books, facts(["2": place(time)]), limit: 10) }
        #expect(list(600) != list(6000) && CarListing.sameButForDetails(list(600), list(6000)))
        #expect(!CarListing.sameButForDetails(list(600), CarListing.books(Array(books.reversed()), facts(), limit: 10)))
    }

    // MARK: Continue

    private let queue = [UpNextBook(id: "p1", title: "Pick", author: "Ana Example", duration: 3600),
                         UpNextBook(id: "s4", title: "Part 4", author: "Ben Example", duration: 7200),
                         UpNextBook(id: "s2", title: "Part 2", author: "Ben Example", duration: 7200)]

    /// The book with what is left of it, then the rest in the order it plays.
    @Test func continueIsTheBookAndUpNext() {
        let sections = CarListing.continuing(books[2], upNext: queue, facts(["2": place(75000 - 600), "s4": place(3600)]), limit: 10)
        #expect(sections.map(\.header) == [nil, "Up Next"])
        #expect(sections[0].rows == [CarRow(id: "2", title: "Dune", detail: hard("5 min left"))])
        #expect(sections[1].rows.map(\.id) == ["p1", "s4", "s2"])
        #expect(sections[1].rows.map(\.detail) == [hard("Ana Example · 1 h"), hard("Ben Example · 1 h left"), hard("Ben Example · 2 h")])
        #expect(CarListing.continuing(nil, upNext: queue, facts(), limit: 10).map(\.header) == ["Up Next"])
        #expect(CarListing.continuing(books[2], upNext: [], facts(), limit: 10).map(\.header) == [nil])
        #expect(CarListing.continuing(nil, upNext: [], facts(), limit: 10).isEmpty)
    }

    @Test func theCarCutsUpNextAtItsEnd() {
        func rows(_ limit: Int) -> [[String]] { CarListing.continuing(books[2], upNext: queue, facts(), limit: limit).map { $0.rows.map(\.id) } }
        #expect(rows(3) == [["2"], ["p1", "s4"]] && rows(1) == [["2"]])
    }

    /// None is left out or moved: the driver sees what will play and what can't.
    @Test func withNoConnectionItSaysWhatIsNotHere() {
        let rows = CarListing.continuing(books[2], upNext: queue, facts(here: ["s4"], isOffline: true), limit: 10).flatMap(\.rows)
        #expect(rows.map(\.id) == ["2", "p1", "s4", "s2"])
        #expect(rows.map(\.detail) == ["Needs a connection", "Needs a connection", hard("Ben Example · 2 h"), "Needs a connection"])
    }

    @Test func theRateButtonStepsAndWraps() {
        #expect(CarListing.nextSpeed(after: 1) == 1.25)
        #expect(CarListing.nextSpeed(after: 1.1) == 1.25)
        #expect(CarListing.nextSpeed(after: 2) == 1)
        #expect(CarListing.nextSpeed(after: 3) == 1)
    }
}
