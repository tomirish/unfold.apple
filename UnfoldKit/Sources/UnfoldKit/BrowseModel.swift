import Foundation
import Observation

/// The calls behind the Library's series, authors, narrators and lists, so tests can stand in for the server.
protocol BrowseAPI: Sendable {
    func names(in libraryID: String) async throws -> LibraryNames
    func authors(in libraryID: String) async throws -> [Author]
    func playlists(in libraryID: String) async throws -> [Playlist]
    func collections(in libraryID: String) async throws -> [Playlist]
    func bookmarks() async throws -> [Bookmark]
}

extension ABSClient: BrowseAPI {
    /// All the names of a library in one answer, which the server keeps ready.
    func names(in libraryID: String) async throws -> LibraryNames {
        try decode(LibraryNames.self, try await get("api/libraries/\(libraryID)/filterdata"))
    }

    /// Every author in one answer. It says who has a photo.
    func authors(in libraryID: String) async throws -> [Author] {
        struct Answer: Decodable { let authors: [Lenient<Author>] }
        return try decode(Answer.self, try await get("api/libraries/\(libraryID)/authors")).authors.compactMap(\.value)
    }

    /// The server makes the picture this wide and keeps its shape, which is often taller.
    public func photo(ofAuthor id: String, width: Int) async throws -> Data {
        try await get("api/authors/\(id)/image", query: [URLQueryItem(name: "width", value: String(width))])
    }
}

/// How the series, authors and narrators are sorted.
public enum ShelfOrder: String, CaseIterable, Sendable {
    case mostBooks, name

    public var title: String {
        switch self {
        case .mostBooks: "Most Books"
        case .name: "A to Z"
        }
    }
}

/// A playlist of the listener's own, or a collection, which everyone with the library has.
public struct BookList: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case playlist, collection
    }

    public let kind: Kind
    public let id: String
    public let name: String
    /// Its books that are in the library on the screen, in the order of the list.
    public let books: [BookSummary]
}

/// The Library by series, author, narrator and list, and the search over all of it.
///
/// It is worked out from the books `LibraryModel` has loaded. With no connection the books on the
/// device stand in for them, so the same screens go on working with less in them.
@MainActor
@Observable
public final class BrowseModel {
    /// The books on the device, set by the app from its downloads.
    public var downloaded: [BookSummary] = []
    public var order: ShelfOrder {
        didSet { defaults.set(order.rawValue, forKey: Self.orderKey) }
    }
    /// Why the lists are not here, or not up to date.
    public private(set) var listsError: ABSError?
    /// Why the bookmarks are not here, or not up to date.
    public private(set) var bookmarksError: ABSError?

    private let library: LibraryModel
    private let api: any BrowseAPI
    private let defaults: UserDefaults
    /// What the server said, for the library it said it about.
    private var names: (library: String, names: LibraryNames)?
    private var authorList: (library: String, authors: [Author])?
    private var listed: (library: String, lists: [(kind: BookList.Kind, list: Playlist)])?
    private var marks: [Bookmark]?
    @ObservationIgnored private var worked: Worked?
    static let orderKey = "shelfOrder"

    /// The shelves and the search as last worked out, and what from.
    private struct Worked {
        let books: [BookSummary]
        let names: LibraryNames
        let authors: [Author]
        let shelves: Shelves
        let search: LibrarySearch
    }

    public convenience init(client: ABSClient, library: LibraryModel) {
        self.init(library: library, api: client)
    }

    init(library: LibraryModel, api: any BrowseAPI, defaults: UserDefaults = .standard) {
        self.library = library
        self.api = api
        self.defaults = defaults
        order = ShelfOrder(rawValue: defaults.string(forKey: Self.orderKey) ?? "") ?? .mostBooks
    }

    // MARK: What is there

    /// The library can't be reached, and what is on the device is all there is to browse.
    public var showsDownloadsOnly: Bool { library.couldNotLoad && !downloaded.isEmpty }

    public var series: [Shelf] { sorted(now.shelves.series) }
    public var authors: [Shelf] { sorted(now.shelves.authors) }
    public var narrators: [Shelf] { sorted(now.shelves.narrators) }

    /// A shelf as it is now, for a page that stays open while the library loads again.
    public func shelf(_ id: Shelf.ID) -> Shelf? {
        let all = now.shelves
        return (all.series + all.authors + all.narrators).first { $0.id == id }
    }

    public func find(_ query: String) -> LibraryFinds { now.search.find(query) }

    /// The playlists, then the collections. Up Next is not among them: it has a screen of its own.
    /// Nil until they were loaded.
    public var lists: [BookList]? {
        guard let listed, listed.library == library.current?.id else { return nil }
        let books = Dictionary(library.books.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return listed.lists.map { kind, list in
            BookList(kind: kind, id: list.id, name: list.name, books: list.bookIDs.compactMap { books[$0] })
        }
    }

    /// Every bookmark in the books of this library, or in the downloads when they are all there is.
    /// Nil until they were loaded.
    public var bookmarks: [BookmarkGroup]? { marks.map { BookmarkGroup.groups(of: $0, in: books) } }

    private var books: [BookSummary] { showsDownloadsOnly ? downloaded : library.books }

    private func sorted(_ byName: [Shelf]) -> [Shelf] {
        guard order == .mostBooks else { return byName }
        return byName.enumerated().map { (shelf: $1, count: $1.count, index: $0) }
            .sorted { ($1.count, $0.index) < ($0.count, $1.index) }
            .map(\.shelf)
    }

    /// Worked out again only when the books or the names changed.
    private var now: Worked {
        let books = books
        let names = names.flatMap { $0.library == library.current?.id ? $0.names : nil } ?? LibraryNames()
        let authors = authorList.flatMap { $0.library == library.current?.id ? $0.authors : nil } ?? []
        if let worked, worked.books == books, worked.names == names, worked.authors == authors { return worked }
        let shelves = Shelves(books: books, names: names, authors: authors)
        let new = Worked(books: books, names: names, authors: authors, shelves: shelves,
                         search: LibrarySearch(books: books, shelves: shelves))
        worked = new
        return new
    }

    // MARK: The server

    /// Asks for the names and the author photos of the library on the screen. Nothing waits for them:
    /// without them the shelves are there too, with names cut at each comma and covers for photos.
    public func load() async {
        guard let id = library.current?.id else { return }
        async let names = api.names(in: id)
        async let authors = api.authors(in: id)
        if let names = try? await names { self.names = (id, names) }
        if let authors = try? await authors { authorList = (id, authors) }
    }

    /// Asks for the playlists and collections. The server sends every detail of each book in them, which
    /// for long lists is a lot, so this is for when the lists are on the screen.
    public func loadLists() async {
        guard let id = library.current?.id else { return }
        // What went wrong in another library is not said of this one.
        if lists == nil { listsError = nil }
        async let playlists = api.playlists(in: id)
        async let collections = api.collections(in: id)
        do {
            let (playlists, collections) = (try await playlists, try await collections)
            guard id == library.current?.id else { return }
            listed = (id, playlists.filter { !$0.isUpNext }.map { (.playlist, $0) } + collections.map { (.collection, $0) })
            listsError = nil
        } catch is CancellationError {
        } catch {
            if id == library.current?.id { listsError = error as? ABSError ?? .server(0) }
        }
    }

    /// Asks for all the bookmarks, which come in one answer.
    public func loadBookmarks() async {
        do {
            marks = try await api.bookmarks()
            bookmarksError = nil
        } catch is CancellationError {
        } catch {
            bookmarksError = error as? ABSError ?? .server(0)
        }
    }
}
