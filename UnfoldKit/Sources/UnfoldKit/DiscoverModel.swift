import Foundation
import Observation

/// The books the page offers while none is in progress: of nothing begun yet, in an order that is another one each
/// day. Worked out here from the library's books and the places in them, beside the screen, after a load and
/// when a book is begun or finished, never as a book plays on.
@MainActor
@Observable
public final class DiscoverModel {
    /// The last that was worked out, unless it is of another library.
    public var books: [BookSummary] {
        guard let worked, worked.source.library == library.current?.id, !library.books.isEmpty else { return [] }
        return worked.books
    }

    private let library: LibraryModel
    private let browse: BrowseModel
    private let upNext: UpNextModel
    private let now: @MainActor () -> Date
    private var worked: (source: Source, books: [BookSummary])?
    /// The newest state asked for, and the work on it. While that runs, newer ones wait for it.
    @ObservationIgnored private var asked: Source?
    @ObservationIgnored private var working: Task<Void, Never>?

    /// What it is worked out from, by what tells one state from another.
    private struct Source: Sendable, Equatable {
        let library: String?
        let rounds: Int
        let turns: Int
        let upNext: Set<String>
        let day: String
    }

    public init(library: LibraryModel, browse: BrowseModel, upNext: UpNextModel, now: @escaping @MainActor () -> Date = { Date() }) {
        self.library = library
        self.browse = browse
        self.upNext = upNext
        self.now = now
        follow()
    }

    private var source: Source {
        Source(library: library.current?.id, rounds: browse.rounds, turns: library.turns, upNext: Set(upNext.books.map(\.id)),
               day: CalendarDay(now(), in: .current).key)
    }

    /// Looks at everything it is made of, and again each time any of it changes. The places
    /// themselves are not among it: they move while a book plays, and `turns` tells what matters here.
    private func follow() {
        let new = withObservationTracking { source } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        guard new != asked else { return }
        asked = new
        guard working == nil else { return }
        working = Task {
            while let source = asked, source != worked?.source, let from = browse.whole {
                let places = library.progress
                let books = await Task.detached(priority: .userInitiated) {
                    Self.pick(from: from.books, shelves: from.shelves, places: places, upNext: source.upNext, day: source.day)
                }.value
                worked = (source, books)
            }
            working = nil
        }
    }

    /// The first books of the series where nothing was heard yet, and the books in no series.
    nonisolated static func pick(from books: [String: BookSummary], shelves: Shelves, places: [String: MediaProgress], upNext: Set<String>,
                                 day: String) -> [BookSummary] {
        func isNew(_ id: String) -> Bool { places[id].map { !$0.isFinished && !$0.isBegun } ?? true }
        let firsts = Set(shelves.series.filter { $0.entries.allSatisfy { isNew($0.id) } }.compactMap { $0.entries.first { $0.book.isPlayable }?.id })
        return books.values
            .filter { book in
                book.isPlayable && isNew(book.id) && !upNext.contains(book.id)
                    && (shelves.places[book.id]?.isEmpty != false || firsts.contains(book.id))
            }
            .map { (book: $0, rank: rank($0.id, on: day)) }
            .sorted { ($0.rank, $0.book.id) < ($1.rank, $1.book.id) }
            .map(\.book)
    }

    /// The same on every launch of the same day, which Swift's own hashes are not (FNV-1a, and a last stir).
    nonisolated private static func rank(_ id: String, on day: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in (day + id).utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        hash = (hash ^ (hash >> 33)) &* 0xff51_afd7_ed55_8ccd
        return hash ^ (hash >> 33)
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
