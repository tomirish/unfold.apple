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

    private let api: any LibraryAPI
    private let defaults: UserDefaults
    static let chosenKey = "chosenLibraryID"

    public init(api: any LibraryAPI, defaults: UserDefaults = .standard) {
        self.api = api
        self.defaults = defaults
    }

    /// The books that match the search, by title or author, ignoring case.
    public var shown: [BookSummary] {
        let words = search.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return books }
        return books.filter {
            $0.title.localizedStandardContains(words) || $0.author.localizedStandardContains(words)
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

    public var address = ""
    public var username = ""
    public var password = ""
    public private(set) var state = State.editing

    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport) {
        self.transport = transport
    }

    public var canSignIn: Bool {
        state != .working && !address.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    /// Shown under the address when it would go over plain http.
    public var unencryptedWarning: String? {
        guard let parsed = try? ServerAddress(parsing: address), !parsed.isEncrypted else { return nil }
        return "This connection isn't encrypted."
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
