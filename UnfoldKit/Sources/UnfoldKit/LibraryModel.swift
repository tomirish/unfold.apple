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
    case title, author, recentlyAdded

    public var title: String {
        switch self {
        case .title: "Title"
        case .author: "Author"
        case .recentlyAdded: "Recently Added"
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
    public private(set) var error: ABSError?
    public private(set) var isLoading = false
    public var search = ""
    /// The books on the phone, which the Downloaded filter shows (set by the app from its downloads).
    public var downloadedIDs: Set<String> = []
    public var filter: ProgressFilter {
        didSet { defaults.set(filter.rawValue, forKey: Self.filterKey) }
    }
    public var sort: BookSort {
        didSet { defaults.set(sort.rawValue, forKey: Self.sortKey) }
    }

    private let api: any LibraryAPI
    private let defaults: UserDefaults
    static let chosenKey = "chosenLibraryID"
    static let filterKey = "libraryFilter"
    static let sortKey = "librarySort"

    public init(api: any LibraryAPI, defaults: UserDefaults = .standard) {
        self.api = api
        self.defaults = defaults
        self.filter = ProgressFilter(rawValue: defaults.string(forKey: Self.filterKey) ?? "") ?? .all
        self.sort = BookSort(rawValue: defaults.string(forKey: Self.sortKey) ?? "") ?? .title
    }

    /// The books that pass the filter and match the search (title or author, ignoring case), in
    /// the chosen order.
    public var shown: [BookSummary] {
        let words = search.trimmingCharacters(in: .whitespaces)
        let kept = books.filter { book in
            (words.isEmpty || book.title.localizedStandardContains(words) || book.author.localizedStandardContains(words))
                && passes(book)
        }
        switch sort {
        case .title: return kept
        case .author: return kept.sorted { ($0.author, $0.title) < ($1.author, $1.title) }
        case .recentlyAdded: return kept.sorted { $0.addedAt > $1.addedAt }
        }
    }

    private func passes(_ book: BookSummary) -> Bool {
        let place = progress[book.id]
        switch filter {
        case .all: return true
        case .inProgress: return place.map { !$0.isFinished && $0.currentTime > 0 } ?? false
        case .notStarted: return place.map { !$0.isFinished && $0.currentTime == 0 } ?? true
        case .finished: return place?.isFinished ?? false
        case .downloaded: return downloadedIDs.contains(book.id)
        }
    }

    public func leftText(for book: BookSummary) -> String {
        DurationText.left(duration: book.duration, progress: progress[book.id])
    }

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            libraries = try await api.libraries()
            let remembered = defaults.string(forKey: Self.chosenKey)
            current = libraries.first { $0.id == remembered } ?? libraries.first
            try await loadBooks()
            error = nil
        } catch let failure as ABSError {
            error = failure
        } catch {
            self.error = .server(0)
        }
    }

    public func choose(_ library: Library) async {
        current = library
        defaults.set(library.id, forKey: Self.chosenKey)
        do {
            try await loadBooks()
        } catch let failure as ABSError {
            error = failure
        } catch {
            self.error = .server(0)
        }
    }

    private func loadBooks() async throws {
        guard let current else {
            books = []
            continueListening = []
            return
        }
        async let all = api.allBooks(in: current.id, pageSize: 200)
        async let started = api.itemsInProgress()
        async let places = api.progress()
        books = try await all
        let inThisLibrary = Set(books.map(\.id))
        continueListening = try await started.filter { inThisLibrary.contains($0.id) }
        progress = try await places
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
        guard !typed.trimmingCharacters(in: .whitespaces).isEmpty else {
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
        } catch {
            result = .problem(Self.message(for: error))
        }
        if address == typed { serverCheck = result }
    }

    /// Checks the server, signs in, and returns the credentials to keep. Nil when it failed.
    public func signIn() async -> Credentials? {
        guard canSignIn else { return nil }
        state = .working
        do {
            let server = try ServerAddress(parsing: address)
            _ = try await ABSClient.status(of: server, transport: transport)
            let credentials = try await ABSClient.signIn(
                to: server, username: username.trimmingCharacters(in: .whitespaces),
                password: password, transport: transport)
            password = ""
            state = .editing
            return credentials
        } catch {
            state = .failed(Self.message(for: error))
            return nil
        }
    }

    public static func message(for error: any Error) -> String {
        switch error {
        case let failure as AddressError: failure.message
        case let failure as ABSError: failure.message
        default: "Something went wrong. Try again."
        }
    }
}
