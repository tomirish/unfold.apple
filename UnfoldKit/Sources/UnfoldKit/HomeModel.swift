import Foundation
import Observation

/// The two calls Home makes for the lists on it, so tests can stand in for the server.
protocol HomeAPI: Sendable {
    func collection(_ id: String) async throws -> Playlist
    func playlist(_ id: String) async throws -> Playlist
}

extension ABSClient: HomeAPI {}

/// A collection or playlist the listener put on Home, as the server had it last.
public struct HomeList: Codable, Sendable, Equatable, Identifiable {
    public let kind: BookList.Kind
    public let id: String
    public fileprivate(set) var name: String
    public let libraryID: String
    var bookIDs: [String]
    var askedAt: Date
    /// The server has it no more, or not for this account.
    public fileprivate(set) var isGone = false
}

/// Home: which rows it has, kept on this device, and the books in those that are worked out here from the
/// library's books and the places in them. All of that happens beside the screen, after a load and when a
/// book is begun or finished, never as a book plays on.
@MainActor
@Observable
public final class HomeModel {
    public var layout: HomeLayout {
        didSet {
            defaults.set(layout.kept, forKey: Self.layoutKey)
            Task { await refreshLists() }
        }
    }
    /// The collections and playlists chosen for Home, those that are off too.
    public private(set) var lists: [HomeList] { didSet { save() } }
    /// The rows that are on, in their order.
    public var rows: [HomeRow] { layout.rows.filter { layout[$0] } }

    /// The next book of each series a book was finished of, the last heard first.
    public var continueSeries: [BookSummary] { shown.continueSeries }
    /// "Book 8 of 22", for the books in `continueSeries` that have a number.
    public var seriesLines: [String: String] { shown.seriesLines }
    /// Books of nothing begun yet, in an order that is another one each day.
    public var discover: [BookSummary] { shown.discover }
    /// The newest books in the library, the last one added first.
    public var recentlyAdded: [BookSummary] { shown.recentlyAdded }
    /// The finished books, the last one first.
    public var listenAgain: [BookSummary] { shown.listenAgain }

    private let api: any HomeAPI
    private let store: DownloadStore
    private let owner: String?
    private let file: URL
    private let library: LibraryModel
    private let browse: BrowseModel
    private let upNext: UpNextModel
    private let defaults: UserDefaults
    private let now: @MainActor () -> Date
    private var worked: (source: Source, shelves: HomeShelves)?
    /// The newest state asked for, and the work on it. While that runs, newer ones wait for it.
    @ObservationIgnored private var asked: Source?
    @ObservationIgnored private var working: Task<Void, Never>?
    static let layoutKey = "homeRows"
    /// The server sends every detail of each book in a list, so one is asked for once an hour at most.
    private static let oldAfter: TimeInterval = 3600

    /// What the rows are worked out from, by what tells one state from another.
    private struct Source: Sendable, Equatable {
        let library: String?
        let rounds: Int
        let turns: Int
        let upNext: Set<String>
        let day: String
        let lists: [BookList.ID: [String]]
    }

    public convenience init(client: ABSClient, library: LibraryModel, browse: BrowseModel, upNext: UpNextModel, store: DownloadStore) {
        self.init(api: client, library: library, browse: browse, upNext: upNext, store: store)
    }

    /// The lists are kept with the downloads, which are cleared when someone else signs in. The rows are the device's.
    init(api: any HomeAPI, library: LibraryModel, browse: BrowseModel, upNext: UpNextModel, store: DownloadStore,
         defaults: UserDefaults = .standard, now: @escaping @MainActor () -> Date = { Date() }) {
        self.api = api
        self.store = store
        owner = store.owner
        file = store.root.appending(path: "homelists.json", directoryHint: .notDirectory)
        self.library = library
        self.browse = browse
        self.upNext = upNext
        self.defaults = defaults
        self.now = now
        let lists = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([HomeList].self, from: $0) } ?? []
        var layout = defaults.stringArray(forKey: Self.layoutKey).map(HomeLayout.init(kept:)) ?? HomeLayout()
        for case .list(let id) in layout.rows where !lists.contains(where: { $0.id == id }) { layout.remove(.list(id)) }
        self.lists = lists
        self.layout = layout
        browse.onLists = { [weak self] in self?.take($0, in: $1) }
        follow()
    }

    /// The last that was worked out, unless it is of another library.
    private var shown: HomeShelves {
        guard let worked, worked.source.library == library.current?.id, !library.books.isEmpty else { return HomeShelves() }
        return worked.shelves
    }

    /// With the row of Up Next off, its books are nowhere else and may be in the others.
    private var source: Source {
        Source(library: library.current?.id, rounds: browse.rounds, turns: library.turns, upNext: layout[.upNext] ? Set(upNext.books.map(\.id)) : [],
               day: CalendarDay(now(), in: .current).key,
               lists: Dictionary(lists.filter { !$0.isGone && $0.libraryID == library.current?.id }.map { ($0.id, $0.bookIDs) },
                                 uniquingKeysWith: { a, _ in a }))
    }

    /// Looks at everything the rows are made of, and again each time any of it changes. The places
    /// themselves are not among it: they move while a book plays, and `turns` tells what matters here.
    private func follow() {
        let new = withObservationTracking { source } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        guard new != asked else { return }
        asked = new
        guard working == nil else { return }
        working = Task {
            while let source = asked, source != worked?.source, let from = browse.forHome {
                let places = library.progress
                let shelves = await Task.detached(priority: .userInitiated) {
                    HomeShelves(books: from.books, shelves: from.shelves, places: places, upNext: source.upNext, day: source.day, lists: source.lists)
                }.value
                worked = (source, shelves)
            }
            working = nil
        }
    }

    // MARK: Collections and playlists

    /// A list on Home with its books, for its row and its page. Nil when it is of another library, or gone.
    public func list(_ id: BookList.ID) -> BookList? {
        guard let list = lists.first(where: { $0.id == id }), let books = shown.lists[id] else { return nil }
        return BookList(kind: list.kind, id: id, name: list.name, books: books)
    }

    /// Puts a list on Home, or takes it off. It was just read, so it is not asked for again now.
    public func choose(_ list: BookList) {
        guard let libraryID = library.current?.id else { return }
        guard !lists.contains(where: { $0.id == list.id }) else { return drop(list.id) }
        lists.append(HomeList(kind: list.kind, id: list.id, name: list.name, libraryID: libraryID, bookIDs: list.books.map(\.id), askedAt: now()))
        layout.add(.list(list.id))
        follow()
    }

    public func drop(_ id: BookList.ID) {
        layout.remove(.list(id))
        lists.removeAll { $0.id == id }
    }

    /// The rows as they were at first, and no lists.
    public func reset() {
        layout = HomeLayout()
        lists = []
    }

    /// Asks for the lists that are on and were not asked for in the last hour, whether or not that got through.
    public func refreshLists() async {
        guard library.error == nil, !library.books.isEmpty else { return }
        for list in lists where layout[.list(list.id)] && list.libraryID == library.current?.id
            && abs(now().timeIntervalSince(list.askedAt)) >= Self.oldAfter {
            change(list.id) { $0.askedAt = now() }
            do {
                let told = try await list.kind == .collection ? api.collection(list.id) : api.playlist(list.id)
                change(list.id) { $0.take(told) }
            } catch ABSError.server(403), ABSError.server(404) {
                change(list.id) { $0.isGone = true }
            } catch {
                // The kept one stays.
            }
        }
    }

    /// The Library or Customize Home loaded all the lists.
    private func take(_ told: [Playlist], in libraryID: String) {
        for list in lists where list.libraryID == libraryID {
            let found = told.first { $0.id == list.id }
            change(list.id) {
                if let found { $0.take(found) } else { $0.isGone = true }
                $0.askedAt = now()
            }
        }
    }

    private func change(_ id: BookList.ID, _ change: (inout HomeList) -> Void) {
        guard let index = lists.firstIndex(where: { $0.id == id }) else { return }
        change(&lists[index])
    }

    private func save() {
        // An answer may come after someone else signed in, whose folder this is then.
        guard store.owner == owner else { return }
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(lists).write(to: file, options: .atomic)
    }

    /// For tests: everything that changed has been worked out.
    func settled() async {
        await browse.settled()
        while source != worked?.source || working != nil {
            await Task.yield()
            await working?.value
        }
    }
}

private extension HomeList {
    mutating func take(_ told: Playlist) {
        name = told.name
        bookIDs = told.bookIDs
        isGone = false
    }
}

struct HomeShelves: Sendable, Equatable {
    private(set) var continueSeries: [BookSummary] = []
    private(set) var seriesLines: [String: String] = [:]
    private(set) var discover: [BookSummary] = []
    private(set) var recentlyAdded: [BookSummary] = []
    private(set) var listenAgain: [BookSummary] = []
    private(set) var lists: [BookList.ID: [BookSummary]] = [:]

    init() {}

    init(books: [String: BookSummary], shelves: Shelves, places: [String: MediaProgress], upNext: Set<String>, day: String,
         lists: [BookList.ID: [String]] = [:]) {
        /// A book just marked finished here has no time until the server tells it.
        func heardAt(_ id: String) -> Double { places[id]?.lastUpdate ?? .infinity }
        func isNew(_ id: String) -> Bool { places[id].map { !$0.isFinished && !$0.isBegun } ?? true }

        // A few seconds of a book that was put away again don't make a series one in progress.
        let heard = places.filter { !$0.value.isPutAway }
        var next: [(entry: Shelf.Entry, count: Int, at: Double)] = []
        for shelf in shelves.series {
            let done = shelf.entries.filter { heard[$0.id]?.isFinished == true }
            guard !done.isEmpty, !shelf.entries.contains(where: { heard[$0.id]?.isBegun == true }),
                  case .carryOn(let book)? = shelf.next(in: heard), !upNext.contains(book.id),
                  let entry = shelf.entries.first(where: { $0.id == book.id }) else { continue }
            next.append((entry, shelf.count, done.map { heardAt($0.id) }.max() ?? 0))
        }
        // A book can be the next one of two series.
        for (entry, count, _) in next.sorted(by: { ($0.at, $1.entry.book.title) > ($1.at, $0.entry.book.title) })
        where !continueSeries.contains(where: { $0.id == entry.id }) {
            continueSeries.append(entry.book)
            seriesLines[entry.id] = Self.line(entry, of: count)
        }

        // The first books of the series where nothing was heard yet, and the books in no series.
        let firsts = Set(shelves.series.filter { $0.entries.allSatisfy { isNew($0.id) } }.compactMap { $0.entries.first { $0.book.isPlayable }?.id })
        discover = books.values
            .filter { book in
                book.isPlayable && isNew(book.id) && !upNext.contains(book.id)
                    && (shelves.places[book.id]?.isEmpty != false || firsts.contains(book.id))
            }
            .map { (book: $0, rank: Self.rank($0.id, on: day)) }
            .sorted { ($0.rank, $0.book.id) < ($1.rank, $1.book.id) }
            .map(\.book)

        self.lists = lists.mapValues { $0.compactMap { books[$0] } }
        recentlyAdded = books.values.sorted { ($0.addedAt, $1.title, $1.id) > ($1.addedAt, $0.title, $0.id) }
        listenAgain = books.values.filter { places[$0.id]?.isFinished == true }
            .sorted { (heardAt($0.id), $1.title, $1.id) > (heardAt($1.id), $0.title, $0.id) }
    }

    /// Nil for a book without a number. The library may hold a part of the series only: "Book 9 of 3" is not said.
    private static func line(_ entry: Shelf.Entry, of count: Int) -> String? {
        guard let number = entry.number else { return nil }
        return entry.place.map { $0.last <= Double(count) } == true ? "Book \(number) of \(count)" : "Book \(number)"
    }

    /// The same on every launch of the same day, which Swift's own hashes are not (FNV-1a, and a last stir).
    private static func rank(_ id: String, on day: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in (day + id).utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        hash = (hash ^ (hash >> 33)) &* 0xff51_afd7_ed55_8ccd
        return hash ^ (hash >> 33)
    }
}
