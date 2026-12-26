import Foundation
import Observation

/// Home: which rows it has, kept on this device, and the books in those that are worked out here from the
/// library's books and the places in them. All of that happens beside the screen, after a load and when a
/// book is begun or finished, never as a book plays on.
@MainActor
@Observable
public final class HomeModel {
    public var layout: HomeLayout {
        didSet { defaults.set(layout.kept, forKey: Self.layoutKey) }
    }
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

    /// What the rows are worked out from, by what tells one state from another.
    private struct Source: Sendable, Equatable {
        let library: String?
        let rounds: Int
        let turns: Int
        let upNext: Set<String>
        let day: String
    }

    public init(library: LibraryModel, browse: BrowseModel, upNext: UpNextModel, defaults: UserDefaults = .standard,
                now: @escaping @MainActor () -> Date = { Date() }) {
        self.library = library
        self.browse = browse
        self.upNext = upNext
        self.defaults = defaults
        self.now = now
        layout = defaults.stringArray(forKey: Self.layoutKey).map(HomeLayout.init(kept:)) ?? HomeLayout()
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
               day: CalendarDay(now(), in: .current).key)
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
                    HomeShelves(books: from.books, shelves: from.shelves, places: places, upNext: source.upNext, day: source.day)
                }.value
                worked = (source, shelves)
            }
            working = nil
        }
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

struct HomeShelves: Sendable, Equatable {
    private(set) var continueSeries: [BookSummary] = []
    private(set) var seriesLines: [String: String] = [:]
    private(set) var discover: [BookSummary] = []
    private(set) var recentlyAdded: [BookSummary] = []
    private(set) var listenAgain: [BookSummary] = []

    init() {}

    init(books: [String: BookSummary], shelves: Shelves, places: [String: MediaProgress], upNext: Set<String>, day: String) {
        /// A book just marked finished here has no time until the server tells it.
        func heardAt(_ id: String) -> Double { places[id]?.lastUpdate ?? .infinity }
        func isNew(_ id: String) -> Bool { places[id].map { !$0.isFinished && !$0.isBegun } ?? true }

        var next: [(entry: Shelf.Entry, count: Int, at: Double)] = []
        for shelf in shelves.series {
            let done = shelf.entries.filter { places[$0.id]?.isFinished == true }
            guard !done.isEmpty, !shelf.entries.contains(where: { places[$0.id]?.isBegun == true }),
                  case .carryOn(let book)? = shelf.next(in: places), !upNext.contains(book.id),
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
