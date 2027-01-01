import Foundation
import Observation

/// The library calls the screens need, so tests can stand in for the server.
public protocol LibraryAPI: Sendable {
    func libraries() async throws -> [Library]
    func allBooks(in libraryID: String, pageSize: Int) async throws -> [BookSummary]
    func itemsInProgress() async throws -> [BookSummary]
    func progress() async throws -> [String: MediaProgress]
}

extension ABSClient: LibraryAPI {}

/// Which books the list shows, by where the person is in them.
public enum ProgressFilter: String, CaseIterable, Sendable {
    case all, inProgress, notStarted, finished, downloaded

    public var title: String {
        switch self {
        case .all: "All"
        case .inProgress: "In Progress"
        case .notStarted: "Not Started"
        case .finished: "Finished"
        case .downloaded: "Downloaded"
        }
    }
}

public enum BookSort: String, CaseIterable, Sendable {
    case title, author, recentlyAdded, length

    public var title: String {
        switch self {
        case .title: "Title"
        case .author: "Author"
        case .recentlyAdded: "Recently Added"
        case .length: "Length"
        }
    }
}

/// The main screen's data: the chosen library, Continue Listening, every book, and search.
@MainActor
@Observable
public final class LibraryModel {
    public private(set) var libraries: [Library] = []
    public private(set) var current: Library?
    public private(set) var books: [BookSummary] = []
    public private(set) var continueListening: [BookSummary] = []
    public private(set) var progress: [String: MediaProgress] = [:]
    /// The finished books. It changes only when one is finished or no longer is, so what hangs on it is not
    /// drawn again while a book plays.
    public private(set) var finished: Set<String> = []
    /// Counts each time the places were read again, or a book was begun or finished here. A place that only
    /// moves on is not counted, so what hangs on this is not worked out again while a book plays.
    public private(set) var turns = 0
    public private(set) var error: ABSError?
    public private(set) var isLoading = false
    public var search = ""
    /// Told the places the server holds, after each load that got them.
    public var onProgress: (([String: MediaProgress]) -> Void)?
    /// Told after each load that got the books.
    @ObservationIgnored public var onLoad: (() -> Void)?
    /// The books on this device (set by the app from its downloads). While the library can't load they stand in for it.
    public var downloaded: [BookSummary] = [] {
        didSet {
            guard downloaded != oldValue else { return }
            downloadedIDs = Set(downloaded.map(\.id))
            standIn()
        }
    }
    /// The same, which the Downloaded filter shows.
    public private(set) var downloadedIDs: Set<String> = []
    /// The newest place this device knows for a book, heard here or told by the server (set by the
    /// app). It decides between the two: the clocks of the devices may differ.
    public var placeHere: ((String) -> MediaProgress?)?
    public var filter: ProgressFilter {
        didSet { defaults.set(filter.rawValue, forKey: Self.filterKey) }
    }
    public var sort: BookSort {
        didSet { defaults.set(sort.rawValue, forKey: Self.sortKey) }
    }

    private let api: any LibraryAPI
    private let defaults: UserDefaults
    private let keptSpeeds: BookSpeeds
    private var speeds: [String: Double]
    private var loads = 0
    private var loadedAt: Date?
    /// The books heard on this device that the server's answers don't have yet, the last one last.
    private var heard: [String] = []
    /// The books taken off Continue Listening here since Unfold was opened, and not played again.
    private var hidden: Set<String> = []
    static let chosenKey = "chosenLibraryID"
    static let filterKey = "libraryFilter"
    static let sortKey = "librarySort"

    public init(api: any LibraryAPI, defaults: UserDefaults = .standard) {
        self.api = api
        self.defaults = defaults
        keptSpeeds = BookSpeeds(defaults: defaults)
        speeds = keptSpeeds.all
        self.filter = ProgressFilter(rawValue: defaults.string(forKey: Self.filterKey) ?? "") ?? .all
        self.sort = BookSort(rawValue: defaults.string(forKey: Self.sortKey) ?? "") ?? .title
    }

    /// False only for a book that is known to be gone: its library is the one loaded, and it is not in it.
    public func mayHave(_ book: DayBook) -> Bool {
        books.isEmpty || book.libraryID.map { $0 != current?.id } ?? false || books.contains { $0.id == book.id }
    }

    /// Nothing to show from the server, whatever the reason: the screens show what is on the device instead.
    public var couldNotLoad: Bool { books.isEmpty && error != nil }
    /// Only what is on the device plays.
    public var isOffline: Bool { error == .offline || couldNotLoad }

    /// The books that pass the filter and match the search (title or author, ignoring case), in
    /// the chosen order.
    public var shown: [BookSummary] { arranged(matching(books)) }

    /// These books by the filter and in the order chosen.
    public func arranged(_ books: [BookSummary]) -> [BookSummary] {
        let kept = books.filter(passes)
        switch sort {
        case .title: return kept
        case .author: return kept.sorted { ($0.author, $0.title) < ($1.author, $1.title) }
        case .recentlyAdded: return kept.sorted { $0.addedAt > $1.addedAt }
        case .length:
            // The shortest first, and those whose length nobody knows last.
            func length(_ book: BookSummary) -> Double { book.duration > 0 ? book.duration : .infinity }
            return kept.sorted { (length($0), $0.title) < (length($1), $1.title) }
        }
    }

    /// Whether the books on this device stand in for a library that can't load.
    public func standsIn(for downloaded: [DownloadedBook]) -> Bool { couldNotLoad && !downloaded.isEmpty }

    /// The books among these that the search finds, all of them with nothing typed. Without a
    /// `query` of its own it is `search`.
    public func matching(_ books: [BookSummary], _ query: String? = nil) -> [BookSummary] {
        let words = (query ?? search).trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return books }
        return books.filter { $0.title.localizedStandardContains(words) || $0.author.localizedStandardContains(words) }
    }

    private func passes(_ book: BookSummary) -> Bool {
        // Only the filters about places look at them: a list that does is drawn again as a book plays.
        switch filter {
        case .all: return true
        case .inProgress: return progress[book.id].map { !$0.isFinished && $0.currentTime > 0 } ?? false
        case .notStarted: return progress[book.id].map { !$0.isFinished && $0.currentTime == 0 } ?? true
        case .finished: return progress[book.id]?.isFinished ?? false
        case .downloaded: return downloadedIDs.contains(book.id)
        }
    }

    /// What is left of a book, or why there is nothing to hear of it.
    public func leftText(for book: BookSummary) -> String {
        guard book.isPlayable else { return !book.isPDF ? BookSummary.noAudio : progress[book.id]?.isFinished == true ? "Finished" : "PDF" }
        return DurationText.left(duration: book.duration, progress: progress[book.id], speed: speed(of: book.id))
    }

    /// The speed a book is heard at on this device.
    public func speed(of id: String) -> Double { speeds[id] ?? 1 }

    /// The player set a speed.
    func readSpeeds() { speeds = keptSpeeds.all }

    public func load() async {
        await counted {
            libraries = try await api.libraries()
            let remembered = defaults.string(forKey: Self.chosenKey)
            current = libraries.first { $0.id == remembered } ?? libraries.first
            try await loadBooks()
        }
    }

    /// Loads again only when the last answer is older than this, or the last load failed: the car asks on every tap of a tab.
    public func load(ifOlderThan age: TimeInterval, now: Date = Date()) async {
        if let loadedAt, error == nil, !books.isEmpty, now.timeIntervalSince(loadedAt) < age { return }
        await load()
    }

    /// The phone and the car may load at the same time.
    private func counted(_ work: () async throws -> Void) async {
        loads += 1
        isLoading = true
        do {
            try await work()
        } catch {
            show(error)
        }
        loads -= 1
        isLoading = loads > 0
    }

    /// A cancelled load (the screen went away) says nothing about the server.
    private func show(_ failure: any Error) {
        if failure is CancellationError { return }
        error = failure as? ABSError ?? .server(0)
        standIn()
    }

    /// The server's own Continue Listening is never kept, so a start with no signal had no book to go on with, not even
    /// one that is on the device. The downloaded books have the places known here, and those begun are in the list, the
    /// one heard last first.
    private func standIn() {
        guard couldNotLoad else { return }
        for id in downloadedIDs where progress[id] == nil { recall(id) }
        func heardAt(_ book: BookSummary) -> Double { progress[book.id]?.lastUpdate ?? 0 }
        continueListening = downloaded.filter { book in
            guard let place = progress[book.id] else { return false }
            return place.isBegun && !place.isFinished && !place.isPutAway && !hidden.contains(book.id)
        }.sorted { heardAt($0) > heardAt($1) }
    }

    /// A book of this library, or one on the device that stands in for it.
    private func known(_ id: String) -> BookSummary? { (couldNotLoad ? downloaded : books).first { $0.id == id } }

    public func choose(_ library: Library) async {
        if library != current {
            books = []
            continueListening = []
        }
        current = library
        defaults.set(library.id, forKey: Self.chosenKey)
        await counted { try await loadBooks() }
    }

    /// The books are what matters: places or Continue Listening that don't load stay as they were.
    /// An answer, or a failure, for a library no longer chosen is dropped.
    private func loadBooks() async throws {
        guard let library = current else {
            books = []
            continueListening = []
            error = nil
            return
        }
        async let all = api.allBooks(in: library.id, pageSize: 200)
        async let started = api.itemsInProgress()
        async let places = api.progress()
        do {
            let (books, begun, reached) = (try await all, try? await started, try? await places)
            guard library == current else { return }
            self.books = books
            loadedAt = Date()
            takeIn(started: begun, places: reached)
            error = nil
            onLoad?()
        } catch {
            if library == current { throw error }
        }
    }

    /// For when Unfold comes to the front: everything after a load that failed, else only the places.
    public func catchUp() async {
        if error == nil { await refreshPlaces() } else { await load() }
    }

    /// Asks the server only where the person is in their books.
    public func refreshPlaces() async {
        guard !books.isEmpty else { return }
        async let started = api.itemsInProgress()
        async let places = api.progress()
        takeIn(started: try? await started, places: try? await places)
    }

    /// Told when a book was taken off Continue Listening here, or is back because the server would not have it.
    @ObservationIgnored var onTakenOff: (() -> Void)?

    /// Taken off Continue Listening here, whatever the server says until it knows.
    func hide(_ id: String) {
        hidden.insert(id)
        heard.removeAll { $0 == id }
        continueListening.removeAll { $0.id == id }
        onTakenOff?()
    }

    /// Whether the listener took a book off Continue Listening, here or on another device.
    func isTakenOff(_ id: String) -> Bool { hidden.contains(id) || progress[id]?.hideFromContinueListening == true }

    /// The server would not have it: the book is back where it was.
    func unhide(_ id: String, at index: Int) {
        guard hidden.remove(id) != nil, let book = known(id) else { return }
        continueListening.insert(book, at: min(index, continueListening.count))
        onTakenOff?()
    }

    private func takeIn(started: [BookSummary]?, places: [String: MediaProgress]?) {
        let inThisLibrary = Set(books.map(\.id))
        continueListening = (started ?? continueListening).filter {
            inThisLibrary.contains($0.id) && !hidden.contains($0.id) && places?[$0.id]?.hideFromContinueListening != true
        }
        guard let places else { return }
        // The server knows, and brings a book back when another device plays it.
        hidden = hidden.filter { places[$0]?.hideFromContinueListening != true }
        progress = places
        let finished = Set(places.filter(\.value.isFinished).keys)
        if finished != self.finished { self.finished = finished }
        turns += 1
        onProgress?(places)
        for id in heard {
            if let here = placeHere?(id), here.currentTime != places[id]?.currentTime || here.isFinished != places[id]?.isFinished {
                show(here, of: id)
            } else {
                heard.removeAll { $0 == id }
            }
        }
    }

    /// The player reached this place, whether or not the server has it yet.
    public func note(_ place: MediaProgress) {
        guard let id = place.libraryItemId else { return }
        hidden.remove(id)
        heard.removeAll { $0 == id }
        heard.append(id)
        show(place, of: id)
    }

    /// For a book's own page: its place now, with what the server just `told` about it.
    public func recall(_ id: String, told: MediaProgress? = nil) {
        if let told { onProgress?([id: told]) }
        if let here = placeHere?(id) ?? told { put(here, of: id) }
    }

    /// The book listened to last comes first; a finished one leaves Continue Listening.
    private func show(_ place: MediaProgress, of id: String) {
        put(place, of: id)
        guard place.isFinished || continueListening.first?.id != id,
              let book = known(id) else { return }
        let wasThere = continueListening.contains { $0.id == id }
        continueListening.removeAll { $0.id == id }
        // A book that is at its beginning and was not in the list is one never begun.
        if place.isBegun || (wasThere && !place.isFinished) { continueListening.insert(book, at: 0) }
    }

    private func put(_ place: MediaProgress, of id: String) {
        let before = progress[id]
        progress[id] = place
        if place.isFinished != finished.contains(id) {
            if place.isFinished { finished.insert(id) } else { finished.remove(id) }
        }
        if before?.isFinished ?? false != place.isFinished || before?.isBegun ?? false != place.isBegun
            || before?.isPutAway ?? false != place.isPutAway { turns += 1 }
    }
}

/// The sign-in form.
@MainActor
@Observable
public final class SignInModel {
    public enum State: Equatable {
        case editing
        case working
        case failed(String)
    }

    /// What the address field shows while the person types: nothing yet, a check under way, the
    /// server found (with its version), or what is wrong with it.
    public enum ServerCheck: Equatable {
        case none
        case checking
        case ready(String)
        case problem(String)
    }

    public var address = ""
    public var username = ""
    public var password = ""
    public private(set) var state = State.editing
    public private(set) var serverCheck = ServerCheck.none

    /// The address a link filled in. The server hears nothing of it before the person taps Sign In or changes it.
    private var prefilled: String?
    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport) {
        self.transport = transport
    }

    public var canSignIn: Bool {
        state != .working && !address.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    /// Looks up the typed address as the person types (the view waits for a pause first). A
    /// result for an address they have since changed is dropped.
    public func checkServer() async {
        let typed = address
        guard !typed.trimmingCharacters(in: .whitespaces).isEmpty, typed != prefilled else {
            serverCheck = .none
            return
        }
        let result: ServerCheck
        do {
            let server = try ServerAddress(parsing: typed)
            serverCheck = .checking
            result = .ready(try await ABSClient.status(of: server, transport: transport).serverVersion ?? "")
        } catch ABSError.offline {
            result = .problem("Can't reach this server.")
        } catch is CancellationError {
            result = .none
        } catch {
            result = .problem(Self.message(for: error))
        }
        if address == typed { serverCheck = result }
    }

    /// Checks the server, signs in, and returns the credentials to keep. Nil when it failed. The
    /// password stays in its field: the system offers to save what is in there when the form goes
    /// away. The form calls `forgetPassword` then.
    public func signIn() async -> Credentials? {
        guard canSignIn else { return nil }
        state = .working
        do {
            let server = try ServerAddress(parsing: address)
            _ = try await ABSClient.status(of: server, transport: transport)
            let credentials = try await ABSClient.signIn(
                to: server, username: username.trimmingCharacters(in: .whitespaces),
                password: password, transport: transport)
            state = .editing
            return credentials
        } catch is CancellationError {
            state = .editing
            return nil
        } catch {
            state = .failed(Self.message(for: error))
            return nil
        }
    }

    public func forgetPassword() { password = "" }

    /// Puts the address of a link in the field, unless the person has typed one.
    public func prefill(_ server: String) {
        guard state != .working, address.trimmingCharacters(in: .whitespaces).isEmpty || address == prefilled else { return }
        prefilled = server
        address = server
        state = .editing
        serverCheck = .none
    }

    /// The address and username of an account the server wants signed in again.
    public func fill(from known: Credentials) {
        address = known.server.typed
        username = known.username
    }

    /// Signed in, but the device refused to keep it.
    public func couldNotSave() {
        state = .failed("Couldn't save your sign-in on this device.")
    }

    public static func message(for error: any Error) -> String {
        switch error {
        case let failure as AddressError: failure.message
        case let failure as ABSError: failure.message
        default: "Something went wrong. Try again."
        }
    }
}
