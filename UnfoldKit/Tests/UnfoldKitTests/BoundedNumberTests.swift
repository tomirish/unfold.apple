import Foundation
import Testing
@testable import UnfoldKit

/// A number too large to be true, from a server or a file on the device. Each of these stopped the app, some of them
/// at every launch.
struct BoundedNumberTests {
    private static func decoded<T: Decodable>(_ type: T.Type, _ text: String) throws -> T { try JSONDecoder().decode(type, from: Data(text.utf8)) }

    private static let item = #"{"id":"b1","addedAt":1e300,"media":{"metadata":{"title":"A Book"},"duration":1e300,"size":9000000000000000000}}"#

    @Test func aBookInTheLibrary() throws {
        let book = try Self.decoded(RawItem.self, Self.item).summary
        #expect(book.duration == 1e13 && book.isPlayable)
        #expect(DurationText.length(book.duration).hasSuffix("min") && !DurationText.clock(book.duration).isEmpty)
        let begun = try Self.decoded(MediaProgress.self, #"{"libraryItemId":"b1","currentTime":-1e300,"duration":1e300,"isFinished":false,"lastUpdate":1e300}"#)
        #expect(!DurationText.lengthAndLeft(duration: book.duration, progress: begun, speed: 0.5).isEmpty)
        let shelf = UnfoldKit.Shelf(kind: .series, name: "A Series", groups: [.init(series: "A Series", entries: [.init(book: book, series: "A Series", number: "1")])], photoID: nil)
        #expect(shelf.facts(in: [:]).contains("1 book"))
    }

    /// Their sizes are added up, and a length stands in for a size that is not told.
    @MainActor @Test func theRoomOfManyBooks() throws {
        let book = try Self.decoded(RawItem.self, Self.item).summary
        let unsized = BookSummary(id: "b2", title: "", author: "", duration: book.duration)
        #expect(DownloadsModel.room(for: Array(repeating: book, count: 5000)) > 0 && DownloadsModel.room(for: Array(repeating: unsized, count: 5000)) > 0)
    }

    @Test func aBookmark() async throws {
        let mark = try Self.decoded(Bookmark.self, #"{"libraryItemId":"b1","time":1e300,"title":"Here"}"#)
        #expect(ABSClient.number(mark.time) == "10000000000000" && !DurationText.clock(mark.time).isEmpty)
    }

    @Test func aPlay() throws {
        let play = try Self.decoded(PlaybackSession.self, #"""
            {"id":"s","libraryItemId":"b1","currentTime":1e300,"duration":1e300,"audioTracks":[{"index":1,"duration":1e300}],
             "chapters":[{"id":0,"start":-1e300,"end":1e300,"title":"One"}]}
            """#)
        #expect(play.duration == 1e13 && play.audioTracks[0].duration == play.duration && play.chapters[0].start == -play.duration)
        #expect(!"\(Duration.seconds(play.duration))".isEmpty)
    }

    @Test func theListening() throws {
        let stats = try Self.decoded(ListeningStats.self, #"""
            {"totalTime":1e300,"today":1e300,"days":{"2026-12-23":1e300,"2026-12-22":60,"999999-01-01":60,"0-01-01":60},
             "items":{"b1":{"id":"b1","timeListening":1e300}},"recentSessions":[{"libraryItemId":"b1","updatedAt":1e300}]}
            """#)
        #expect(stats.totalTime == 1e13 && stats.days?.count == 2)
        let place = try Self.decoded(MediaProgress.self, #"{"libraryItemId":"b1","currentTime":5,"isFinished":true,"finishedAt":1e300}"#)
        let recap = ListeningRecap(stats: stats, progress: ["b1": place], books: { _ in nil }, series: { _ in nil }, lastHeard: { _ in nil },
                                   now: Date(timeIntervalSince1970: 1_798_070_400), timeZone: .gmt)
        #expect(Int(recap.seconds / 3600) > 0 && recap.finished.count == 1)
        for seconds in stats.days?.values.map(\.self) ?? [] { #expect(!DurationText.brief(seconds).isEmpty) }
    }

    /// Kept by a version that took any number.
    @Test func aDownloadOnTheDevice() throws {
        let book = try Self.decoded(DownloadedBook.self, #"""
            {"id":"b1","title":"A Book","author":"","duration":1e300,"chapters":[],"files":[],"downloadedAt":0,"size":9000000000000000000}
            """#)
        #expect(book.duration == 1e13 && book.size == 10_000_000_000_000)
    }

    @Test func thePagesOfTheListening() async throws {
        let transport = FakeTransport { _ in HTTPResponse(status: 200, body: Data(#"{"sessions":[],"numPages":-9223372036854775808}"#.utf8)) }
        let client = ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: transport), transport: transport)
        #expect(try await MonthBooks(api: client).books(of: CalendarMonth(year: 2026, month: 12)).isEmpty)
    }

    /// What is true stays as it was sent.
    @Test func anyOtherNumberStays() throws {
        let place = try Self.decoded(MediaProgress.self, #"{"currentTime":61.25,"isFinished":false,"lastUpdate":1798070400123}"#)
        #expect(place.currentTime == 61.25 && place.lastUpdate == 1_798_070_400_123 && place.duration == nil)
        #expect(throws: DecodingError.self) { try Self.decoded(MediaProgress.self, #"{"isFinished":false}"#) }
        #expect(throws: DecodingError.self) { try Self.decoded(MediaProgress.self, #"{"currentTime":"5","isFinished":false}"#) }
    }
}
