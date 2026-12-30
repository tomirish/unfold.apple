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

    @Test func groupsTheLibraryByFirstLetter() {
        let sections = CarListing.library(books, limit: 100, sectionLimit: 30)
        #expect(sections.map(\.header) == ["#", "A", "D", "E"])
        #expect(sections.last?.rows.map(\.id) == ["5", "3"])
        #expect(sections.first?.rows.first?.detail == "George Orwell")
    }

    @Test func cutsTheLibraryToWhatTheCarShows() {
        let sections = CarListing.library(books, limit: 2, sectionLimit: 30)
        #expect(sections.flatMap(\.rows).map(\.id) == ["4", "1"])
    }

    @Test func dropsHeadersWhenThereAreTooManyLetters() {
        let sections = CarListing.library(books, limit: 100, sectionLimit: 2)
        #expect(sections.count == 1 && sections[0].header == nil && sections[0].rows.count == 5)
    }

    @Test func continueListeningShowsTimeLeft() {
        let progress = ["2": MediaProgress(libraryItemId: "2", currentTime: 75000 - 600, duration: 75000, isFinished: false)]
        let sections = CarListing.continueListening([books[2]], progress: progress, speed: { $0 == "2" ? 2 : 1 }, limit: 10)
        #expect(sections.first?.rows.first?.detail == "5 min left")
        #expect(CarListing.continueListening([], progress: [:], speed: { _ in 1 }, limit: 10).isEmpty)
    }

    @Test func listsDownloads() {
        let saved = DownloadedBook(id: "d1", title: "Three Parts", author: "Ben Example", duration: 180, chapters: [],
                                   files: [], downloadedAt: Date())
        #expect(CarListing.downloaded([saved], limit: 10).first?.rows == [CarRow(id: "d1", title: "Three Parts", detail: "Ben Example")])
        #expect(CarListing.downloaded([], limit: 10).isEmpty)
    }

    // MARK: Up Next

    private let picks = [UpNextBook(id: "p1", title: "Pick", author: "Ana Example", duration: 3600)]
    private let series = ["s4", "s2"].map { UpNextBook(id: $0, title: "Part \($0)", author: "Ben Example", duration: 7200) }

    private func upNext(picked: [UpNextBook], limit: Int = 10, needsDownload: Bool = false, on device: Set<String> = []) -> [CarSection] {
        CarListing.upNext(picked: picked, fromSeries: series, seriesName: "Lanterns", progress: [:], speed: { _ in 1 }, limit: limit, downloaded: device,
                          isOffline: needsDownload)
    }

    /// The order they play in: the picks, then the rest of the series, as the queue has them.
    @Test func upNextIsInTheOrderItPlays() {
        let sections = upNext(picked: picks)
        #expect(sections.map(\.header) == ["Your Picks", "Lanterns"])
        #expect(sections.map { $0.rows.map(\.id) } == [["p1"], ["s4", "s2"]])
        #expect(sections[0].rows[0].detail == "Ana Example · 1 h 0 min")
        // One kind alone needs no heading, but the series says which it is.
        #expect(upNext(picked: []).map(\.header) == ["Lanterns"])
        #expect(CarListing.upNext(picked: picks, fromSeries: [], seriesName: nil, progress: [:], speed: { _ in 1 }, limit: 10, downloaded: [], isOffline: false)
            .map(\.header) == [nil])
        #expect(CarListing.upNext(picked: [], fromSeries: [], seriesName: nil, progress: [:], speed: { _ in 1 }, limit: 10, downloaded: [], isOffline: true).isEmpty)
    }

    @Test func theCarCutsUpNextAtItsEnd() {
        #expect(upNext(picked: picks, limit: 2).map { $0.rows.map(\.id) } == [["p1"], ["s4"]])
        #expect(upNext(picked: picks, limit: 1).map { $0.rows.map(\.id) } == [["p1"]])
    }

    /// None is left out or moved: the driver sees what will play and what can't.
    @Test func withNoConnectionItSaysWhatIsNotHere() {
        let rows = upNext(picked: picks, needsDownload: true, on: ["s4"]).flatMap(\.rows)
        #expect(rows.map(\.id) == ["p1", "s4", "s2"])
        #expect(rows.map(\.detail) == ["Needs a connection", "Ben Example · 2 h 0 min", "Needs a connection"])
    }

    @Test func theRateButtonStepsAndWraps() {
        #expect(CarListing.nextSpeed(after: 1) == 1.25)
        #expect(CarListing.nextSpeed(after: 1.1) == 1.25)
        #expect(CarListing.nextSpeed(after: 2) == 1)
        #expect(CarListing.nextSpeed(after: 3) == 1)
    }
}
