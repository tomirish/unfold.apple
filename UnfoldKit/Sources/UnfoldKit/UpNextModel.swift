import Foundation
import Observation

/// What plays after this book: the listener's own picks, then the rest of the series.
///
/// The picks are a playlist on the server, one for each library, so every device has the same. The
/// series is not in it: each device works it out from the same books and places, so it is right on all
/// of them with nothing to keep in step. A pick leaves the playlist when it begins to play.
///
/// The last list is kept on the device, so the next book is known with no connection. Taking a book
/// off, or playing it, works without one too; adding and reordering need the server.
@MainActor
@Observable
public final class UpNextModel {
    /// The listener's own picks, in their order.
    public private(set) var picked: [UpNextBook] = []
    /// The rest of the series, in its order, without the picks.
    public private(set) var fromSeries: [UpNextBook] = []
    /// The series those are from.
    public private(set) var seriesName: String?
    /// Whether the rest of the series follows the picks. Without it only the picks play on.
    public var continuesSeries: Bool {
        didSet {
            defaults.set(continuesSeries, forKey: Self.continuesKey)
            settle()
        }
    }
    /// Why the last change didn't work, in words for the screen.
    public var problem: String?
    /// Told the whole list each time it changes. The widget shows the first three.
    @ObservationIgnored public var onChange: (([UpNextBook]) -> Void)?

    /// Everything up next, in the order it plays.
    public var books: [UpNextBook] { picked + fromSeries }

    /// The book loaded in the player, or the last one that was.
    @ObservationIgnored public private(set) var playing: String?
    /// The book in the player now, set by the app. Its audio must stay.
    @ObservationIgnored public var loadedBook: (() -> String?)?
    var loaded: String? { loadedBook?() }

    private let api: any UpNextAPI
    private let library: LibraryModel
    private let store: DownloadStore
    private let owner: String?
    private let file: URL
    private let defaults: UserDefaults
    private let now: @MainActor () -> Date
    @ObservationIgnored private var saved: Saved
    @ObservationIgnored private var last: Task<Void, Never>?
    /// The last look for the playlist got an answer, so finding none means there is none.
    @ObservationIgnored private var isAnswered = false
    /// How long ago a series was heard for a book outside any series to lead back to it.
    private static let recent: TimeInterval = 30 * 86_400
    static let continuesKey = "upNextContinuesSeries"

    private struct Saved: Codable {
        var libraryID: String?
        /// Unfold's playlist in each library.
        var playlists: [String: String] = [:]
        var picks: [UpNextBook] = []
        /// Played or taken off here, and still to be taken off on the server.
        var taken: [Taken] = []
        var shelf: Shelf?
        var current: String?
        /// A book that had been finished when it was opened: the listener hears its series again.
        var again: String?
        /// The current book is in no series.
        var isAlone = false
    }

    private struct Taken: Codable, Equatable {
        let bookID: String
        let playlistID: String
    }

    /// A series, and the book in it that the listener has got to.
    private struct Shelf: Codable {
        let series: SeriesRef
        var books: [SeriesBook]
        var bookID: String
        func has(_ id: String) -> Bool { books.contains { $0.book.id == id } }
    }

    public convenience init(client: ABSClient, library: LibraryModel, store: DownloadStore) {
        self.init(api: client, library: library, store: store)
    }

    /// The list is kept with the downloads, which are cleared when someone else signs in.
    init(api: any UpNextAPI, library: LibraryModel, store: DownloadStore, defaults: UserDefaults = .standard,
         now: @escaping @MainActor () -> Date = { Date() }) {
        self.api = api
        self.defaults = defaults
        continuesSeries = defaults.object(forKey: Self.continuesKey) as? Bool ?? true
        self.library = library
        self.now = now
        self.store = store
        owner = store.owner
        file = store.root.appending(path: "upnext.json", directoryHint: .notDirectory)
        saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        settle()
    }

    // MARK: What plays next

    /// The whole rule for the end of a book: the first book up next plays, unless the listener asked
    /// to sleep at the end of a chapter. A timer that still has minutes left goes on in the next book.
    public func next(whenSleepIs sleep: SleepTimer) -> String? {
        if case .endOfChapter = sleep { return nil }
        settle()
        return books.first?.id
    }

    /// The book that plays when this one ends, for the one in the player or the one it would go on with: `inSeries`
    /// finds the next of its series where the list here follows another book.
    public func next(after bookID: String, inSeries: (String) -> BookSummary?) -> BookSummary? {
        if bookID == current { return books.first { $0.id != bookID }?.summary }
        return picked.first { $0.id != bookID }?.summary ?? (continuesSeries ? inSeries(bookID) : nil)
    }

    /// The book of the same series the listener came from, whose speed a book without its own takes.
    public func bookBefore(_ bookID: String) -> String? {
        guard let shelf = saved.shelf, shelf.has(bookID), shelf.bookID != bookID else { return nil }
        return shelf.bookID
    }

    /// Whether a book had been finished when it was opened, and its series is heard again.
    public func isHeardAgain(_ bookID: String) -> Bool { saved.again == bookID }

    /// The player loaded a book, whoever chose it.
    public func opened(_ bookID: String) {
        if places()(bookID)?.isFinished == true { saved.again = bookID }
        guard bookID != playing else {
            settle()
            return
        }
        playing = bookID
        takeOff([bookID])
        Task { await refresh() }
    }

    /// A book was begun, finished or no longer is, which changes what is left of its series.
    func placesTurned() { settle() }

    // MARK: The listener's changes

    /// Not the book playing, nor one that is a pick already.
    public func canAdd(_ bookID: String) -> Bool { bookID != playing && !picked.contains { $0.id == bookID } }

    /// Adds books at the end of the picks. One that was there from the series becomes a pick.
    public func add(_ bookIDs: [String]) async {
        let new = bookIDs.filter(canAdd)
        guard !new.isEmpty else { return }
        await change { try await self.put(new, in: $0) }
    }

    /// A book was started from a playlist or a collection: the ones after it there come next, in their
    /// order. The picks there were follow them, since a list cleared by a tap can't be had back. The
    /// playlist itself stays as it is.
    public func goOn(through bookIDs: [String], after bookID: String) async {
        guard let place = bookIDs.firstIndex(of: bookID) else { return }
        let next = bookIDs[(place + 1)...].filter { $0 != playing }
        guard !next.isEmpty else { return }
        await change { library in
            _ = try await self.put(next, in: library)
            return try await self.rearrange(in: library) { ids in next.filter(ids.contains) + ids.filter { !next.contains($0) } }
        }
    }

    /// The person's other playlists and the collections of the library on the screen.
    public func otherLists() async throws -> [Playlist] {
        guard let library = library.current?.id else { return [] }
        return try await api.playlists(in: library).filter { !$0.isUpNext } + api.collections(in: library)
    }

    /// Takes picks off, at once here and as soon as it can be on the server.
    public func remove(_ bookIDs: [String]) async {
        takeOff(bookIDs)
        await alone { try? await self.sendTaken() }
    }

    /// Moves picks, as a list's drag to reorder gives them. They go before the same book on the
    /// server, or the next one still there, whatever another device did to the list meanwhile.
    public func move(from offsets: IndexSet, to offset: Int) async {
        let moving = offsets.map { picked[$0].id }
        let after = picked.indices.filter { $0 >= offset && !offsets.contains($0) }.map { picked[$0].id }
        func moved(_ ids: [String]) -> [String] {
            var rest = ids.filter { !moving.contains($0) }
            rest.insert(contentsOf: moving.filter(ids.contains), at: rest.firstIndex(where: after.contains) ?? rest.endIndex)
            return rest
        }
        let before = saved.picks
        let byID = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        saved.picks = moved(before.map(\.id)).compactMap { byID[$0] }
        settle()
        let went = await change { try await self.rearrange(in: $0, moved) }
        if !went {
            saved.picks = before.filter { !isTaken($0.id) }
            settle()
        }
    }

    // MARK: The server

    /// Reads the picks and the series again. The app calls it once the library has loaded and when it
    /// comes to the front. What can't be read stays as it was.
    public func refresh() async {
        await alone {
            if let library = self.library.current?.id {
                self.show(library)
                try? await self.sendTaken()
                if let playlist = try? await self.find(in: library), self.library.current?.id == library {
                    self.saved.picks = playlist.books
                } else if self.saved.playlists[library] == nil, self.isAnswered {
                    self.saved.picks = []
                }
                try? await self.loadSeries()
            }
            self.settle()
        }
    }

    /// The picks are those of the library on the screen.
    private func show(_ libraryID: String) {
        guard saved.libraryID != libraryID else { return }
        saved.libraryID = libraryID
        saved.picks = []
    }

    /// One change at a time. False when it did not work; `problem` then says why.
    @discardableResult
    private func change(_ work: @escaping @MainActor (String) async throws -> Playlist?) async -> Bool {
        guard let library = library.current?.id else {
            problem = ABSError.offline.message
            return false
        }
        var went = false
        await alone {
            self.show(library)
            do {
                if let playlist = try await work(library), self.library.current?.id == library { self.saved.picks = playlist.books }
                self.problem = nil
                went = true
            } catch {
                self.problem = Self.words(for: error)
            }
            self.settle()
        }
        return went
    }

    private static func words(for error: any Error) -> String {
        switch error {
        case ABSError.server(400): "Your server doesn't have this book any more."
        case let error where isGone(error): "Your server doesn't let this account keep Up Next."
        default: (error as? ABSError)?.message ?? "Couldn't change Up Next."
        }
    }

    /// A change in the list waits for the one before it.
    private func alone(_ work: @escaping @MainActor () async -> Void) async {
        let before = last
        let task = Task {
            await before?.value
            await work()
        }
        last = task
        await task.value
    }

    private static func isGone(_ error: any Error) -> Bool {
        switch error {
        case ABSError.server(403), ABSError.server(404): true
        default: false
        }
    }

    /// Unfold's playlist in a library, or nil when there is none. The one known here is asked for
    /// alone: a list of all playlists holds every book in full.
    private func find(in libraryID: String) async throws -> Playlist? {
        isAnswered = false
        if let id = saved.playlists[libraryID] {
            do {
                return try await api.playlist(id)
            } catch let error where Self.isGone(error) {
                saved.playlists[libraryID] = nil
            }
        }
        let playlist: Playlist?
        do {
            playlist = Self.oldest(try await api.playlists(in: libraryID))
        } catch let error where Self.isGone(error) {
            playlist = nil
        }
        isAnswered = true
        saved.playlists[libraryID] = playlist?.id
        return playlist
    }

    private func put(_ bookIDs: [String], in library: String) async throws -> Playlist {
        try await sendTaken()
        if let playlist = try await find(in: library) {
            do {
                return try await api.add(bookIDs, to: playlist.id)
            } catch let error where Self.isGone(error) {
                saved.playlists[library] = nil
            }
        }
        return try await create(in: library, with: bookIDs)
    }

    private func rearrange(in library: String, _ order: ([String]) -> [String]) async throws -> Playlist? {
        for isLast in [false, true] {
            guard let playlist = try await find(in: library) else { return nil }
            do {
                return try await api.reorder(playlist.id, to: order(playlist.bookIDs))
            } catch ABSError.server(400) where !isLast {
                // The list changed in between.
            }
        }
        return nil
    }

    /// Every device must settle on the same one.
    private static func oldest(_ playlists: [Playlist]) -> Playlist? {
        playlists.filter(\.isUpNext).min { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    /// Another device may have made one at the same moment. Whoever comes last sees both, and puts
    /// its books in the older one instead of the one it just made.
    private func create(in libraryID: String, with bookIDs: [String]) async throws -> Playlist {
        var playlist = try await api.createUpNext(in: libraryID, with: bookIDs)
        if let older = Self.oldest((try? await api.playlists(in: libraryID)) ?? []), older.id != playlist.id,
           let joined = try? await api.add(bookIDs, to: older.id) {
            try? await api.deletePlaylist(playlist.id)
            playlist = joined
        }
        saved.playlists[libraryID] = playlist.id
        return playlist
    }

    // MARK: Taking off

    private func isTaken(_ bookID: String) -> Bool {
        saved.taken.contains { $0.bookID == bookID && $0.playlistID == saved.libraryID.flatMap { saved.playlists[$0] } }
    }

    private func takeOff(_ bookIDs: [String]) {
        if let playlist = saved.libraryID.flatMap({ saved.playlists[$0] }) {
            saved.taken += saved.picks.filter { bookIDs.contains($0.id) && !isTaken($0.id) }.map { Taken(bookID: $0.id, playlistID: playlist) }
        }
        settle()
    }

    private func sendTaken() async throws {
        for (playlist, taken) in Dictionary(grouping: saved.taken, by: \.playlistID) {
            do {
                try await api.remove(taken.map(\.bookID), from: playlist)
            } catch let error where Self.isGone(error) {
                // The playlist went, and the book with it.
            }
            if playlist == saved.libraryID.flatMap({ saved.playlists[$0] }) {
                saved.picks.removeAll { book in taken.contains { $0.bookID == book.id } }
            }
            saved.taken.removeAll(where: taken.contains)
        }
    }

    // MARK: The series

    /// The book the list follows on: the one loaded, else the one heard last.
    var current: String? { playing ?? heardLast { _ in true }?.id ?? saved.current }

    /// The same with what is known of it.
    var currentBook: UpNextBook? {
        guard let current else { return nil }
        if let book = saved.shelf?.books.first(where: { $0.book.id == current })?.book { return book.isPlayable ? book : nil }
        return library.books.first { $0.id == current }.map(UpNextBook.init)
    }

    private func heardLast(where fits: (BookSummary) -> Bool) -> (id: String, at: Double)? {
        library.books.compactMap { book -> (id: String, at: Double)? in
            // One marked as finished with no place was heard elsewhere, whenever that was.
            guard let place = library.progress[book.id], place.currentTime > 0, fits(book) else { return nil }
            return (book.id, place.lastUpdate ?? 0)
        }.max { $0.at < $1.at }
    }

    /// Where the current book stands in its series, and every book there.
    var seriesPlace: (id: String, number: Double?, books: Set<String>)? {
        guard let shelf = saved.shelf, let entry = shelf.books.first(where: { $0.book.id == current }) else { return nil }
        return (shelf.series.id, entry.number?.first, Set(shelf.books.map(\.book.id)))
    }

    /// The places in all books. This device's own are read from the disk once, and only when a book is
    /// asked for that the server told nothing of.
    private func places() -> (String) -> MediaProgress? {
        var here: [String: KnownPlace]?
        return { [library, store] bookID in
            if let told = library.progress[bookID] { return told }
            let known = here ?? store.listening.lastPlaces()
            here = known
            return known[bookID].map(MediaProgress.init)
        }
    }

    /// The series of the current book. A book outside any series, a pick say, leads back to the
    /// series heard before it.
    private func loadSeries() async throws {
        guard !library.books.isEmpty, let current else { return }
        var from = current
        if isAlone(current) {
            let since = (now().timeIntervalSince1970 - Self.recent) * 1000
            guard let before = heardLast(where: { !$0.seriesName.isEmpty && $0.id != current }), before.at >= since else {
                saved.shelf = nil
                return
            }
            from = before.id
        }
        let all: [SeriesRef]
        if let shelf = saved.shelf, !following(from, in: shelf.books, places()).isEmpty {
            all = [shelf.series]
        } else {
            all = try await api.series(of: from)
        }
        var best: (shelf: Shelf, score: (Int, Int))?
        for series in all {
            let books = try await api.books(in: series)
            let place = places()
            // Of several series, the one that goes on, then the one most was heard of.
            let score = (following(from, in: books, place).isEmpty ? 0 : 1,
                         books.filter { place($0.book.id).map { $0.isFinished || $0.currentTime > 0 } ?? false }.count)
            if best == nil || score > best!.score { best = (Shelf(series: series, books: books, bookID: from), score) }
        }
        // The player may have gone on to another book meanwhile; its own reading follows.
        guard current == self.current else { return }
        saved.shelf = best?.shelf
    }

    private func following(_ bookID: String, in books: [SeriesBook], _ place: (String) -> MediaProgress?) -> [UpNextBook] {
        SeriesOrder.following(bookID, in: books, isAgain: saved.again == bookID, place: place)
    }

    /// Whether a book is in no series. One not known here may be in some.
    private func isAlone(_ bookID: String) -> Bool {
        if let book = library.books.first(where: { $0.id == bookID }) { return book.seriesName.isEmpty }
        if let pick = saved.picks.first(where: { $0.id == bookID }) { return pick.seriesName.isEmpty }
        return saved.current == bookID && saved.isAlone
    }

    // MARK: Putting it together

    /// Works the list out from what is known, keeps it, and tells of a change.
    private func settle() {
        let before = books
        let current = self.current
        if let current {
            saved.isAlone = isAlone(current)
            saved.current = current
            if saved.shelf?.has(current) == true { saved.shelf?.bookID = current }
        }
        picked = saved.picks.filter { $0.isPlayable && $0.id != playing && !isTaken($0.id) }
        var rest: [UpNextBook] = []
        if continuesSeries, let shelf = saved.shelf, shelf.bookID == current || saved.isAlone {
            let place = places()
            rest = following(shelf.bookID, in: shelf.books, place)
            // Back from a pick: the book it came between goes on first.
            if shelf.bookID != current, place(shelf.bookID)?.isFinished != true,
               let book = shelf.books.first(where: { $0.book.id == shelf.bookID })?.book, book.isPlayable {
                rest.insert(book, at: 0)
            }
        }
        fromSeries = rest.filter { book in !picked.contains { $0.id == book.id } }
        seriesName = fromSeries.isEmpty ? nil : saved.shelf?.series.name
        // An answer may come after someone else signed in, whose folder this is then.
        if store.owner == owner {
            try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
            try? JSONEncoder().encode(saved).write(to: file, options: .atomic)
        }
        if books != before { onChange?(books) }
    }
}
