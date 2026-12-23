import Foundation
import Testing
@testable import UnfoldKit

struct BookmarkAPITests {
    private func client(_ net: FakeTransport) -> ABSClient {
        ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
                  transport: net)
    }

    @Test func readsBookmarksFromMe() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("me")) }
        let marks = try await client(net).bookmarks()
        #expect(marks.map(\.title) == ["Where the bell rings"])
        #expect(marks.first?.time == 61.5)
    }

    @Test func addPostsTimeAndTitle() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("bookmark-create")) }
        let made = try await client(net).addBookmark(to: "item1", at: 61.5, title: "Where the bell rings")
        let sent = try #require(net.requests.first)
        #expect(sent.httpMethod == "POST" && sent.path == "/api/me/item/item1/bookmark")
        #expect(sent.bodyJSON["time"] as? Double == 61.5)
        #expect(made.title == "Where the bell rings")
    }

    @Test func deleteNamesTheTimeAsTheServerReadsIt() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }
        try await client(net).deleteBookmark(Bookmark(libraryItemId: "item1", time: 61.5, title: "x"))
        try await client(net).deleteBookmark(Bookmark(libraryItemId: "item1", time: 60, title: "y"))
        #expect(net.requests.map(\.path) == ["/api/me/item/item1/bookmark/61.5", "/api/me/item/item1/bookmark/60"])
        #expect(net.requests.allSatisfy { $0.httpMethod == "DELETE" })
    }

    @Test func renamePatchesWithTheSameTime() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }
        try await client(net).renameBookmark(Bookmark(libraryItemId: "item1", time: 12, title: "old"), to: "new")
        let sent = try #require(net.requests.first)
        #expect(sent.httpMethod == "PATCH" && sent.bodyJSON["title"] as? String == "new" && sent.bodyJSON["time"] as? Double == 12)
    }

    @Test func sessionsCarryChapters() throws {
        let session = try JSONDecoder().decode(PlaybackSession.self, from: Fixture.data("play"))
        #expect(session.chapters.map(\.title) == ["Part 1", "Part 2", "Part 3"])
        #expect(session.chapters.index(at: 61.5) == 1)
        #expect(session.chapters.index(at: 0) == 0)
        #expect([Chapter]().index(at: 5) == nil)
    }
}

final class FakeBookmarkAPI: BookmarkAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Bookmark] = [Bookmark(libraryItemId: "b", time: 90, title: "Later"),
                                      Bookmark(libraryItemId: "b", time: 10, title: "Early"),
                                      Bookmark(libraryItemId: "other", time: 5, title: "Elsewhere")]
    var failing = false

    func bookmarks() async throws -> [Bookmark] { lock.withLock { stored } }
    func addBookmark(to bookID: String, at time: Double, title: String) async throws -> Bookmark {
        if failing { throw ABSError.offline }
        return Bookmark(libraryItemId: bookID, time: time, title: title)
    }
    func renameBookmark(_ bookmark: Bookmark, to title: String) async throws {}
    func deleteBookmark(_ bookmark: Bookmark) async throws {}
}

@MainActor
struct BookmarksModelTests {
    @Test func loadsThisBooksInTimeOrder() async {
        let model = BookmarksModel(bookID: "b", api: FakeBookmarkAPI())
        await model.load()
        #expect(model.bookmarks.map(\.title) == ["Early", "Later"])
    }

    @Test func addRenameDelete() async {
        let model = BookmarksModel(bookID: "b", api: FakeBookmarkAPI())
        await model.load()
        await model.add(at: 50, title: "Middle")
        #expect(model.bookmarks.map(\.title) == ["Early", "Middle", "Later"])
        await model.rename(model.bookmarks[1], to: "  Halfway ")
        #expect(model.bookmarks[1].title == "Halfway")
        await model.delete(model.bookmarks[0])
        #expect(model.bookmarks.map(\.title) == ["Halfway", "Later"])
    }

    @Test func aFailureIsShownNotThrown() async {
        let api = FakeBookmarkAPI()
        api.failing = true
        let model = BookmarksModel(bookID: "b", api: api)
        await model.add(at: 1, title: "x")
        #expect(model.error == .offline)
        #expect(model.bookmarks.isEmpty)
    }

    @Test func defaultTitleNamesTheChapter() {
        let chapters = [Chapter(id: 0, start: 0, end: 50, title: "Part 1"), Chapter(id: 1, start: 50, end: 110, title: "Part 2")]
        #expect(BookmarksModel.defaultTitle(at: 61.5, chapters: chapters) == "Part 2, 0:11")
        #expect(BookmarksModel.defaultTitle(at: 61.5, chapters: []) == "1:01")
    }
}

@MainActor
struct LibraryFilterTests {
    private func model() async -> LibraryModel {
        let model = LibraryModel(api: FakeLibraryAPI(), defaults: UserDefaults(suiteName: "unfold-filter-\(UUID().uuidString)")!)
        await model.load()
        return model
    }

    @Test func filtersByProgress() async {
        let model = await model()
        model.filter = .inProgress
        #expect(model.shown.map(\.id) == ["2"])
        model.filter = .notStarted
        #expect(model.shown.map(\.id) == ["1", "3"])
        model.filter = .finished
        #expect(model.shown.isEmpty)
        model.filter = .downloaded
        #expect(model.shown.isEmpty)
        model.downloadedIDs = ["3"]
        #expect(model.shown.map(\.id) == ["3"])
    }

    @Test func sortsByAuthorAndRecentlyAdded() async {
        let model = await model()
        model.sort = .author
        #expect(model.shown.map(\.author) == ["Frank Herbert", "Jane Austen", "Ursula K. Le Guin"])
        model.sort = .recentlyAdded
        #expect(model.shown.map(\.id) == ["3", "2", "1"])
    }

    @Test func remembersFilterAndSort() async {
        let store = UserDefaults(suiteName: "unfold-filter-\(UUID().uuidString)")!
        let first = LibraryModel(api: FakeLibraryAPI(), defaults: store)
        first.filter = .finished
        first.sort = .author
        let second = LibraryModel(api: FakeLibraryAPI(), defaults: store)
        #expect(second.filter == .finished && second.sort == .author)
    }
}
