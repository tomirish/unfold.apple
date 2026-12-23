import Foundation

/// The bookmarks of one book, the newest first.
public struct BookmarkGroup: Sendable, Equatable, Identifiable {
    public let book: BookSummary
    public let bookmarks: [Bookmark]
    public var id: String { book.id }

    /// The book marked last comes first. Bookmarks in books that are not among these are left out: the
    /// server keeps them when a book is deleted, and sends those of every library.
    static func groups(of bookmarks: [Bookmark], in books: [BookSummary]) -> [BookmarkGroup] {
        let byID = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func madeAt(_ bookmark: Bookmark) -> Double { bookmark.createdAt ?? 0 }
        return Dictionary(grouping: bookmarks, by: \.libraryItemId).compactMap { id, marks in
            byID[id].map { book in
                BookmarkGroup(book: book, bookmarks: marks.sorted { (madeAt($0), $0.time) > (madeAt($1), $1.time) })
            }
        }.sorted { a, b in
            let x = madeAt(a.bookmarks[0]), y = madeAt(b.bookmarks[0])
            return x == y ? a.id < b.id : x > y
        }
    }
}

extension Player {
    /// Plays a book from this place, whichever book is loaded. Nothing moves when it can't be opened,
    /// or when the listener chose another book meanwhile.
    public func play(_ bookmark: Bookmark) async {
        await play(bookmark.libraryItemId)
        if failure == nil, session?.libraryItemId == bookmark.libraryItemId { seek(to: bookmark.time) }
    }
}
