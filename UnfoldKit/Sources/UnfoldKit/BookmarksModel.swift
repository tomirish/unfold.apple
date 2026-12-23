import Foundation
import Observation

/// One book's bookmarks: list, add, rename, delete. Newest changes win; the list stays in time order.
@MainActor
@Observable
public final class BookmarksModel {
    public private(set) var bookmarks: [Bookmark] = []
    public private(set) var error: ABSError?

    public let bookID: String
    private let api: any BookmarkAPI

    public init(bookID: String, api: any BookmarkAPI) {
        self.bookID = bookID
        self.api = api
    }

    public func load() async {
        await run { bookmarks = try await api.bookmarks().filter { $0.libraryItemId == bookID }.sorted { $0.time < $1.time } }
    }

    /// A title for a new bookmark: the chapter and the time in it, or the time in the book.
    public static func defaultTitle(at time: Double, chapters: [Chapter]) -> String {
        guard let i = chapters.index(at: time) else { return DurationText.clock(time) }
        return "\(chapters[i].title), \(DurationText.clock(time - chapters[i].start))"
    }

    /// False when it could not be added; `error` says why.
    @discardableResult
    public func add(at time: Double, title: String) async -> Bool {
        await run {
            let made = try await api.addBookmark(to: bookID, at: time, title: title)
            bookmarks = (bookmarks.filter { $0.time != made.time } + [made]).sorted { $0.time < $1.time }
        }
    }

    public func rename(_ bookmark: Bookmark, to title: String) async {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        await run {
            try await api.renameBookmark(bookmark, to: clean)
            bookmarks = bookmarks.map {
                $0.time == bookmark.time ? Bookmark(libraryItemId: bookID, time: $0.time, title: clean, createdAt: $0.createdAt) : $0
            }
        }
    }

    public func delete(_ bookmark: Bookmark) async {
        await run {
            try await api.deleteBookmark(bookmark)
            bookmarks.removeAll { $0.time == bookmark.time }
        }
    }

    @discardableResult
    private func run(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            error = nil
            return true
        } catch is CancellationError {
            // The screen went away: nothing to say.
        } catch {
            self.error = error as? ABSError ?? .server(0)
        }
        return false
    }
}
