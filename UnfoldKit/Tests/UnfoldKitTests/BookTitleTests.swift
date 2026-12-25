import Foundation
import Testing
@testable import UnfoldKit

/// "(Unabridged)" at the end of a title is not shown, wherever the title comes from.
struct BookTitleTests {
    @Test(arguments: [
        ("Lantern Bay (Unabridged)", "Lantern Bay"),
        ("Lantern Bay (UNABRIDGED) ", "Lantern Bay"),
        ("Lantern Bay [unabridged]", "Lantern Bay"),
        ("Lantern Bay: Harbor, Book 2 (Unabridged)", "Lantern Bay: Harbor, Book 2"),
        ("Lantern Bay (Abridged)", "Lantern Bay (Abridged)"),
        ("Lantern Bay (Unabridged): A Story", "Lantern Bay (Unabridged): A Story"),
        ("Lantern Bay Unabridged", "Lantern Bay Unabridged"),
        ("Lantern Bay (Unabridged Edition)", "Lantern Bay (Unabridged Edition)"),
        ("(Unabridged)", "(Unabridged)"),
        ("Unabridged", "Unabridged"),
        (" Lantern Bay ", " Lantern Bay "),
        ("", ""),
    ])
    func onlyTheEndGoes(from: String, shown: String) {
        #expect(BookTitle(wrappedValue: from).wrappedValue == shown)
    }

    private let long = "Lantern Bay (Unabridged)", short = "Lantern Bay"

    private func read<T: Decodable>(_ type: T.Type, _ json: String) throws -> T { try JSONDecoder().decode(type, from: Data(json.utf8)) }

    @Test func aBookOfTheServer() throws {
        let item = try read(RawItem.self, #"{"id":"b","media":{"metadata":{"title":"\#(long)"}}}"#)
        #expect(item.summary.title == short && item.book.title == short)
        #expect(try read(RawItem.self, #"{"id":"b","media":{"metadata":{"title":null}}}"#).summary.title == "Untitled")
    }

    @Test func thePlayer() throws {
        let session = try read(PlaybackSession.self, #"{"id":"s","libraryItemId":"b","displayTitle":"\#(long)"}"#)
        #expect(session.displayTitle == short && session.starting(at: 5).displayTitle == short)
        #expect(try read(PlaybackSession.self, #"{"id":"s","libraryItemId":"b"}"#).displayTitle == nil)
    }

    @Test func whatWasListenedTo() throws {
        let stats = try read(ListeningStats.self, #"""
            {"items":{"b":{"id":"b","timeListening":60,"mediaMetadata":{"title":"\#(long)","authors":[]}}},
             "recentSessions":[{"id":"s","displayTitle":"\#(long)","timeListening":60,"date":"2026-12-23"},{"id":"t","timeListening":5}]}
            """#)
        #expect(stats.items?.map(\.title) == [short])
        #expect(stats.recentSessions.map(\.displayTitle) == [short, nil] && stats.recentSessions.first?.date == "2026-12-23")
        for told in [#""displayTitle":"\#(long)""#, #""mediaMetadata":{"title":"\#(long)","authors":[]}"#] {
            #expect(try read(ListenedSession.self, #"{"id":"s","libraryItemId":"b",\#(told)}"#).title == short)
        }
    }

    @Test func upNextAndTheListsOfTheServer() async throws {
        let transport = FakeTransport { _ in
            HTTPResponse(status: 200, body: Data(#"{"results":[{"id":"p","name":"Winter (Unabridged)","items":[{"libraryItemId":"b","libraryItem":{"id":"b","media":{"metadata":{"title":"Lantern Bay (Unabridged)"}}}}]}]}"#.utf8))
        }
        let client = ABSClient(server: Sample.server, keeper: TokenKeeper(store: StubbornStore(Sample.credentials()), transport: transport), transport: transport)
        let list = try #require(try await client.playlists(in: "a").first)
        #expect(list.books.map(\.title) == [short])
        // Only a book's title is one: a list is called what its owner called it.
        #expect(list.name == "Winter (Unabridged)")
    }

    /// Files an older Unfold wrote. They are written again as they were, but for the title.
    @Test func whatIsOnTheDevice() throws {
        func again<T: Codable>(_ type: T.Type, _ json: String, _ title: (T) -> String, key: String = "title") throws {
            let value = try read(type, json)
            #expect(title(value) == short)
            let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
            #expect(written[key] as? String == short && written["id"] as? String == "b")
        }
        try again(DownloadedBook.self, #"{"id":"b","title":"\#(long)","author":"","duration":60,"chapters":[],"files":[],"downloadedAt":0}"#, \.title)
        try again(DownloadedBook.self, #"{"id":"b","title":"\#(long)","author":"","duration":60,"chapters":[],"files":[],"downloadedAt":0}"#, \.summary.title)
        try again(UpNextBook.self, #"{"id":"b","title":"\#(long)","author":"","duration":60,"size":0,"seriesName":"","isPlayable":true}"#, \.title)
        try again(WidgetNext.self, #"{"id":"b","title":"\#(long)","author":""}"#, \.title)
        try again(WidgetBook.self, #"{"id":"b","title":"\#(long)","author":"","place":0,"duration":60,"speed":1,"isPlaying":false,"written":0}"#, \.title)
        try again(LocalSession.self, #"""
            {"id":"b","libraryItemId":"b","displayTitle":"\#(long)","displayAuthor":"","duration":60,"currentTime":7,"timeListening":7,
             "startTime":0,"startedAt":1,"updatedAt":2,"mediaType":"book","playMethod":3,"mediaPlayer":"AVPlayer"}
            """#, \.displayTitle, key: "displayTitle")
    }
}
