import Foundation
import Testing
@testable import UnfoldKit

private let pacific = TimeZone(identifier: "America/Los_Angeles")!

/// A time on December 23 in Los Angeles, in minutes after midnight.
private func at(_ minutes: Double) -> Date { ISO8601DateFormatter().date(from: "2026-12-23T08:00:00Z")!.addingTimeInterval(minutes * 60) }

/// Heard for so many minutes, from one minute of the day until another.
private func session(_ start: Double, _ end: Double, heard: Double? = nil, day: String = "2026-12-23", item: String = "b1") -> ListenedSession {
    ListenedSession(id: "\(item)-\(start)", day: CalendarDay(key: day), itemID: item, title: item, isPodcast: false, seconds: (heard ?? end - start) * 60,
                    libraryID: "lib", startedAt: at(start), updatedAt: at(end))
}

private func text(_ sitting: Sitting, on key: String = "2026-12-23", locale: String = "en_US") -> String {
    sitting.text(on: day(key), timeZone: pacific, locale: Locale(identifier: locale)).replacing("\u{202f}", with: " ")
}

struct SittingTests {
    @Test func aSittingIsFromItsStartToItsEnd() {
        #expect(Sitting.all(of: [session(430, 485)]).map { text($0) } == ["7:10 AM to 8:05 AM"])
        #expect(Sitting.all(of: [session(430, 485)]).map { text($0, locale: "de_DE") } == ["7:10 to 8:05"])
        // Less than a minute of the clock.
        #expect(Sitting.all(of: [session(430, 430.5)]).map { text($0) } == ["7:10 AM"])
    }

    @Test func aShortPauseMakesNoNewSittingAndALongOneDoes() {
        let sessions = [session(740, 760), session(485, 500), session(430, 471), session(514.9, 520)]
        #expect(Sitting.all(of: sessions).map { text($0) } == ["7:10 AM to 8:40 AM", "12:20 PM to 12:40 PM"])
        #expect(Sitting.all(of: [session(430, 470), session(485, 500)]).count == 2)
        // Two devices at once: the later end counts.
        #expect(Sitting.all(of: [session(430, 500), session(440, 450)]).map { text($0) } == ["7:10 AM to 8:20 AM"])
    }

    /// Left open through a long pause, or with a time that somebody else's place moved.
    @Test func anEndThatIsNotSureIsNotTold() {
        #expect(Sitting.all(of: [session(430, 600, heard: 30)]).map { text($0) } == ["Started 7:10 AM"])
        #expect(Sitting.all(of: [session(430, 474, heard: 30)]).map { text($0) } == ["7:10 AM to 7:54 AM"])
        #expect(Sitting.all(of: [session(430, 445, heard: 30)]).map { text($0) } == ["Started 7:10 AM"])
        // What comes after stands by itself.
        #expect(Sitting.all(of: [session(430, 600, heard: 30), session(605, 635)]).map { text($0) } == ["Started 7:10 AM", "10:05 AM to 10:35 AM"])
    }

    /// Over midnight all of it is the first day's, as its time is.
    @Test func midnightStaysWithTheDayItBeganOn() {
        #expect(text(Sitting(start: at(1430), end: at(1460))) == "11:50 PM to 12:20 AM")
    }

    /// A server in UTC files what is heard after 4 in the afternoon here under the next day.
    @Test func aDayByAnotherClockIsNamed() {
        #expect(text(Sitting(start: at(1030), end: at(1085)), on: "2026-12-24") == "Wed 5:10 PM to 6:05 PM")
        #expect(text(Sitting(start: at(1030), end: nil), on: "2026-12-24") == "Started Wed 5:10 PM")
    }

    @Test func aBookOfTheDayHasItsOwnSittings() async throws {
        struct Shelf: SessionsAPI {
            let sessions: [ListenedSession]
            func listeningSessions(page: Int, size: Int) async throws -> SessionPage { SessionPage(sessions: sessions, pages: 1) }
            func listeningSessions(of item: String, page: Int, size: Int) async throws -> SessionPage { try await listeningSessions(page: page, size: size) }
        }
        let shelf = Shelf(sessions: [session(800, 820), session(700, 710, item: "b2"), session(430, 485), session(430, 485, day: "2026-12-22")])
        let books = try await MonthBooks(api: shelf).books(of: CalendarMonth(year: 2026, month: 12))[day("2026-12-23")]
        #expect(books?.map(\.id) == ["b1", "b2"] && books?.map(\.libraryID) == ["lib", "lib"])
        #expect(books?.map { $0.sittings.map { text($0) } } == [["7:10 AM to 8:05 AM", "1:20 PM to 1:40 PM"], ["11:40 AM to 11:50 AM"]])
    }
}
