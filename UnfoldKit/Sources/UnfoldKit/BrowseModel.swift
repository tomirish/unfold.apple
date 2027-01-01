import Foundation
import Observation

/// The calls behind the Library's series, authors, narrators, ebooks and lists, so tests can stand in for the server.
protocol BrowseAPI: Sendable {
    func names(in libraryID: String) async throws -> LibraryNames
    func authors(in libraryID: String) async throws -> [Author]
    func ebooks(in libraryID: String) async throws -> Set<String>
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

    /// The books with something to read: an ebook as their main file, or any that comes with an audiobook. A server that
    /// doesn't know the filter answers with all its books: then only those count whose row names an ebook.
    func ebooks(in libraryID: String) async throws -> Set<String> {
        struct Row: Decodable {
            struct Media: Decodable { let ebookFormat: String? }
            let id: String
            let media: Media
        }
        struct Answer: Decodable { let results: [Lenient<Row>] }
        func rows(_ kind: String) async throws -> [Row] {
            let data = try await get("api/libraries/\(libraryID)/items", query: [
                URLQueryItem(name: "filter", value: "ebooks.\(Data(kind.utf8).base64EncodedString())"),
                URLQueryItem(name: "minified", value: "1"),
                URLQueryItem(name: "limit", value: "0"),
            ])
            return try decode(Answer.self, data).results.compactMap(\.value)
        }
        async let main = rows("ebook")
        async let supplementary = rows("supplementary")
        let (own, others) = (try await main, try await supplementary)
        let named = own.filter { $0.media.ebookFormat != nil }
        return Set((named.count == own.count ? named + others : named).map(\.id))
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
    public enum Kind: Sendable {
        case playlist, collection
    }

    public let kind: Kind
    public let id: String
    public let name: String
    /// Its books that are in the library on the screen, in the order of the list.
    public let books: [BookSummary]

    /// The book its one button plays: the first that was not heard out, or the first again.
    public func next(in places: [String: MediaProgress]) -> BookSummary? {
        let playable = books.filter(\.isPlayable)
        return playable.first { places[$0.id]?.isFinished != true } ?? playable.first
    }
}

/// The Library by series, author, narrator and list, and the search over all of it.
///
/// It is worked out from the books `LibraryModel` has loaded. With no connection the books on the
/// device stand in for them, so the same screens go on working with less in them.
///
/// The working out follows every change by itself and never holds up the screen: it runs beside it,
/// and what was there stays until the new is ready.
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
    /// Why the ebooks are not here, or not up to date.
    public private(set) var ebooksError: ABSError?
    /// Why the bookmarks are not here, or not up to date.
    public private(set) var bookmarksError: ABSError?

    /// What is typed in the search field, and what it found. The finds follow a moment later.
    public var query = "" {
        didSet { if query != oldValue { look() } }
    }
    public private(set) var finds = LibraryFinds()
    /// The finds are still those of what was typed before.
    public private(set) var isLooking = false

    private let library: LibraryModel
    private let api: any BrowseAPI
    private let defaults: UserDefaults
    /// What the server said, for the library it said it about.
    private var names: (library: String, names: LibraryNames)?
    private var authorList: (library: String, authors: [Author])?
    private var listed: (library: String, lists: [(kind: BookList.Kind, list: Playlist)])?
    /// With the books there were when it was asked.
    private var readable: (library: String, among: [BookSummary], ids: Set<String>)?
    private var marks: [Bookmark]?
    private var worked: Worked? { didSet { rounds += 1 } }
    /// Counts the times it was worked out.
    public private(set) var rounds = 0
    /// The newest state asked for, and the work on it. While that runs, newer ones wait for it.
    @ObservationIgnored private var asked: Source?
    @ObservationIgnored private var working: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var looks = 0
    static let orderKey = "shelfOrder"

    /// What the shelves are worked out from.
    private struct Source: Sendable, Equatable {
        let library: String?
        let isDownloads: Bool
        let books: [BookSummary]
        let names: LibraryNames
        let authors: [Author]
    }

    private struct Worked: Sendable {
        let source: Source
        let byName: Shelves
        let byCount: Shelves
        let shelves: [Shelf.ID: Shelf]
        let books: [String: BookSummary]
        let newest: [BookSummary]
        let search: LibrarySearch
        /// More than anybody scrolls through: all of them are a sort of the books.
        static let mostNew = 50

        init(_ source: Source) {
            self.source = source
            byName = Shelves(books: source.books, names: source.names, authors: source.authors)
            byCount = byName.byCount
            shelves = Dictionary((byName.series + byName.authors + byName.narrators).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            books = Dictionary(source.books.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            newest = Array(source.books.sorted { $0.addedAt > $1.addedAt }.prefix(Self.mostNew))
            search = LibrarySearch(books: source.books, shelves: byName)
        }
    }

    public convenience init(client: ABSClient, library: LibraryModel) {
        self.init(library: library, api: client)
    }

    init(library: LibraryModel, api: any BrowseAPI, defaults: UserDefaults = .standard) {
        self.library = library
        self.api = api
        self.defaults = defaults
        order = ShelfOrder(rawValue: defaults.string(forKey: Self.orderKey) ?? "") ?? .mostBooks
        follow()
    }

    // MARK: What is there

    /// The library can't be reached, and what is on the device is all there is to browse.
    public var showsDownloadsOnly: Bool { library.couldNotLoad && !downloaded.isEmpty }

    public var series: [Shelf] { sorted?.series ?? [] }
    public var authors: [Shelf] { sorted?.authors ?? [] }
    public var narrators: [Shelf] { sorted?.narrators ?? [] }

    /// The books added to the library last, the newest first. The car has the same list.
    public var newest: [BookSummary] { now?.newest ?? [] }

    /// Nothing has been worked out yet for this library: empty lists don't mean that there is nothing.
    public var isWorking: Bool { now == nil }

    /// A shelf as it is now, for a page that stays open while the library loads again.
    public func shelf(_ id: Shelf.ID) -> Shelf? { now?.shelves[id] }

    /// Nil for a book outside this library.
    public func book(_ id: String) -> BookSummary? { now?.books[id] }

    /// The series a book is in, with its number in each. None for a book outside this library.
    public func series(of bookID: String) -> [Shelf.Entry] { now?.byName.places[bookID] ?? [] }

    /// "Read by Zoë Reader", for a row of the book. Nil when the server names nobody.
    public func readBy(_ book: BookSummary) -> String? {
        LibraryNames.readBy(book.narrator, known: names.flatMap { $0.library == library.current?.id ? $0.names.narrators : nil } ?? [])
    }

    /// The books that come with a PDF or an ebook, by title. Nil until the server was asked; with no connection those
    /// on the device.
    public var ebooks: [BookSummary]? {
        if showsDownloadsOnly {
            return downloaded.filter(\.hasEbook).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        guard let readable, readable.library == library.current?.id else { return nil }
        return library.books.filter { readable.ids.contains($0.id) }
    }

    /// The server was asked about the books there are now.
    public var areEbooksUpToDate: Bool { readable.map { $0.library == library.current?.id && $0.among == library.books } ?? false }

    /// The playlists, then the collections. Up Next is not among them: it has a screen of its own.
    /// Nil until they were loaded.
    public var lists: [BookList]? {
        guard let listed, listed.library == library.current?.id else { return nil }
        let books = now?.books ?? [:]
        return listed.lists.map { kind, list in
            BookList(kind: kind, id: list.id, name: list.name, books: list.bookIDs.compactMap { books[$0] })
        }
    }

    /// Every bookmark in the books of this library, or in the downloads when they are all there is.
    /// Nil until they were loaded.
    public var bookmarks: [BookmarkGroup]? { marks.map { BookmarkGroup.groups(of: $0, in: books) } }

    /// The books of the library, or those on the device that stand in for them.
    public var books: [BookSummary] { showsDownloadsOnly ? downloaded : library.books }

    private var sorted: Shelves? { order == .mostBooks ? now?.byCount : now?.byName }

    /// The last that was worked out, unless it is of another library, or of none of the books there are by now.
    private var now: Worked? {
        worked.flatMap {
            $0.source.library == library.current?.id && $0.source.isDownloads == showsDownloadsOnly && (!$0.source.books.isEmpty || books.isEmpty) ? $0 : nil
        }
    }

    /// The books of the library by name with their shelves, for Discover. Nil while there are only downloads.
    var whole: (books: [String: BookSummary], shelves: Shelves)? {
        now.flatMap { $0.source.isDownloads ? nil : ($0.books, $0.byName) }
    }

    // MARK: Working it out

    private var source: Source {
        let id = library.current?.id
        return Source(library: id, isDownloads: showsDownloadsOnly, books: books,
                      names: names.flatMap { $0.library == id ? $0.names : nil } ?? LibraryNames(),
                      authors: authorList.flatMap { $0.library == id ? $0.authors : nil } ?? [])
    }

    /// Looks at everything the shelves are made of, and again each time any of it changes.
    func follow() {
        let new = withObservationTracking { source } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        guard new != asked else { return }
        asked = new
        guard working == nil else { return }
        working = Task {
            while let source = asked, source != worked?.source {
                worked = await Task.detached(priority: .userInitiated) { Worked(source) }.value
                look()
            }
            working = nil
        }
    }

    /// Searches beside the screen. An answer to what was typed before is dropped.
    private func look() {
        looks += 1
        let mine = looks, query = query
        guard let search = now?.search, !query.isEmpty else {
            if !finds.isEmpty { finds = LibraryFinds() }
            isLooking = now == nil && !query.isEmpty
            return
        }
        isLooking = true
        looking = Task {
            let found = await Task.detached(priority: .userInitiated) { search.find(query) }.value
            guard mine == looks else { return }
            if found != finds { finds = found }
            isLooking = false
        }
    }

    /// For tests: everything that changed has been worked out.
    func settled() async {
        while source != worked?.source || working != nil {
            await Task.yield()
            await working?.value
        }
        await looking?.value
    }

    // MARK: The server

    /// Asks for the names and the author photos of the library on the screen. Nothing waits for them:
    /// without them the shelves are there too, with names cut at each comma and covers for photos.
    public func load() async {
        guard let id = library.current?.id else { return }
        async let names = api.names(in: id)
        async let authors = api.authors(in: id)
        // Both at once, so it is worked out once.
        let answers = (names: try? await names, authors: try? await authors)
        if let names = answers.names { self.names = (id, names) }
        if let authors = answers.authors { authorList = (id, authors) }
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

    /// Asks which books come with something to read. The server looks through its files for that, so this is for when the
    /// ebooks or their number are on the screen. Without the books there is nothing to ask about.
    public func loadEbooks() async {
        let books = library.books
        guard let id = library.current?.id, !books.isEmpty else { return }
        if ebooks == nil { ebooksError = nil }
        do {
            let ids = try await api.ebooks(in: id)
            guard id == library.current?.id else { return }
            readable = (id, books, ids)
            ebooksError = nil
        } catch is CancellationError {
        } catch {
            if id == library.current?.id { ebooksError = error as? ABSError ?? .server(0) }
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
