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
        let sections = CarListing.continueListening([books[2]], progress: progress, limit: 10)
        #expect(sections.first?.rows.first?.detail == DurationText.left(duration: 75000, progress: progress["2"]))
        #expect(CarListing.continueListening([], progress: [:], limit: 10).isEmpty)
    }

    @Test func listsDownloads() {
        let saved = DownloadedBook(id: "d1", title: "Three Parts", author: "Ben Example", duration: 180, chapters: [],
                                   files: [], downloadedAt: Date())
        #expect(CarListing.downloaded([saved], limit: 10).first?.rows == [CarRow(id: "d1", title: "Three Parts", detail: "Ben Example")])
        #expect(CarListing.downloaded([], limit: 10).isEmpty)
    }

    @Test func theRateButtonStepsAndWraps() {
        #expect(CarListing.nextSpeed(after: 1) == 1.25)
        #expect(CarListing.nextSpeed(after: 1.1) == 1.25)
        #expect(CarListing.nextSpeed(after: 2) == 1)
        #expect(CarListing.nextSpeed(after: 3) == 1)
    }
}
