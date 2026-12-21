import Foundation
import Observation

/// A downloaded book as it sits on the phone: enough to play it with no connection.
public struct DownloadedBook: Codable, Sendable, Equatable, Identifiable {
    public struct File: Codable, Sendable, Equatable {
        public let track: AudioTrack
        public let name: String
    }

    public let id: String
    public let title: String
    public let author: String
    public let duration: Double
    public let chapters: [Chapter]
    public let files: [File]
    public var downloadedAt: Date

    /// How the library shows it when the server can't be reached.
    public var summary: BookSummary {
        BookSummary(id: id, title: title, author: author, duration: duration)
    }
}

/// The folder downloads live in: one folder per book, a manifest that says it is complete, and
/// the listening done offline, waiting to go to the server.
public struct DownloadStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Application Support/Downloads, kept out of iCloud backups (the books can be downloaded again).
    public static func standard() throws -> DownloadStore {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        var root = base.appending(path: "Downloads", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        return DownloadStore(root: root)
    }

    public func folder(for bookID: String) -> URL {
        root.appending(path: Self.safe(bookID), directoryHint: .isDirectory)
    }

    public func fileURL(for bookID: String, name: String) -> URL {
        folder(for: bookID).appending(path: name, directoryHint: .notDirectory)
    }

    /// The cover saved with a download, so the library looks the same with no connection.
    public func coverURL(for bookID: String) -> URL {
        folder(for: bookID).appending(path: "cover.jpg", directoryHint: .notDirectory)
    }

    public func book(_ id: String) -> DownloadedBook? {
        guard let data = try? Data(contentsOf: folder(for: id).appending(path: "manifest.json")),
              let book = try? JSONDecoder().decode(DownloadedBook.self, from: data),
              book.files.allSatisfy({ FileManager.default.fileExists(atPath: fileURL(for: id, name: $0.name).path()) })
        else { return nil }
        return book
    }

    public func all() -> [DownloadedBook] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { book($0.lastPathComponent) }.sorted { $0.title < $1.title }
    }

    public func save(_ book: DownloadedBook) throws {
        try write(book, as: "manifest.json")
        try? FileManager.default.removeItem(at: folder(for: book.id).appending(path: "plan.json"))
    }

    /// A download under way: what it will be once every file is in. Kept on disk, so a download
    /// the system finishes while Unfold isn't running still completes when it next opens.
    public func savePlan(_ book: DownloadedBook) throws {
        try write(book, as: "plan.json")
    }

    public func plan(_ id: String) -> DownloadedBook? {
        guard let data = try? Data(contentsOf: folder(for: id).appending(path: "plan.json")) else { return nil }
        return try? JSONDecoder().decode(DownloadedBook.self, from: data)
    }

    public func plans() -> [DownloadedBook] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { plan($0.lastPathComponent) }
    }

    /// How many of a book's files are on the phone.
    public func filesPresent(_ book: DownloadedBook) -> Int {
        book.files.filter { FileManager.default.fileExists(atPath: fileURL(for: book.id, name: $0.name).path()) }.count
    }

    private func write(_ book: DownloadedBook, as name: String) throws {
        try FileManager.default.createDirectory(at: folder(for: book.id), withIntermediateDirectories: true)
        try JSONEncoder().encode(book).write(to: folder(for: book.id).appending(path: name), options: .atomic)
    }

    public func delete(_ bookID: String) throws {
        let folder = folder(for: bookID)
        if FileManager.default.fileExists(atPath: folder.path()) { try FileManager.default.removeItem(at: folder) }
    }

    /// Ids come from the server; keep them to one plain path segment.
    static func safe(_ id: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = String(id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? "_" : cleaned
    }

    /// Downloads belong to one account on one server. Signing in as someone else, or to another
    /// server, clears them; signing back in as the same person keeps them.
    public func claim(for owner: String) {
        let file = root.appending(path: "owner.txt")
        let previous = try? String(contentsOf: file, encoding: .utf8)
        if let previous, previous != owner {
            for item in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                try? FileManager.default.removeItem(at: item)
            }
        }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? Data(owner.utf8).write(to: file, options: .atomic)
    }

    // MARK: Listening done offline

    private var pendingURL: URL { root.appending(path: "pending-sessions.json") }

    public func pendingSessions() -> [LocalSession] {
        guard let data = try? Data(contentsOf: pendingURL) else { return [] }
        return (try? JSONDecoder().decode([LocalSession].self, from: data)) ?? []
    }

    public func savePending(_ sessions: [LocalSession]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(sessions).write(to: pendingURL, options: .atomic)
    }

    // MARK: The last place heard, for starting a downloaded book with no connection

    private var positionsURL: URL { root.appending(path: "positions.json") }

    public func position(of bookID: String) -> Double? {
        positions()[bookID]
    }

    public func setPosition(_ time: Double, of bookID: String) {
        var all = positions()
        all[bookID] = time
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: positionsURL, options: .atomic)
    }

    private func positions() -> [String: Double] {
        guard let data = try? Data(contentsOf: positionsURL) else { return [:] }
        return (try? JSONDecoder().decode([String: Double].self, from: data)) ?? [:]
    }
}

/// Listening done with no connection, sent with POST /api/session/local when it comes back.
/// The `play_local_` prefix is how the server knows it came from a phone.
public struct LocalSession: Codable, Sendable, Equatable {
    public let id: String
    public let libraryItemId: String
    public let displayTitle: String
    public let displayAuthor: String
    public let duration: Double
    public var currentTime: Double
    public var timeListening: Double
    public let startTime: Double
    public let startedAt: Double
    public var updatedAt: Double
    public var mediaType = "book"
    public var playMethod = 3
    public var mediaPlayer = "AVPlayer"
    public var deviceInfo: DeviceInfo?

    public init(libraryItemId: String, displayTitle: String, displayAuthor: String, duration: Double,
                startTime: Double, now: Date, device: DeviceInfo? = nil) {
        self.id = "play_local_\(UUID().uuidString.lowercased())"
        self.deviceInfo = device
        self.libraryItemId = libraryItemId
        self.displayTitle = displayTitle
        self.displayAuthor = displayAuthor
        self.duration = duration
        self.currentTime = startTime
        self.timeListening = 0
        self.startTime = startTime
        self.startedAt = now.timeIntervalSince1970 * 1000
        self.updatedAt = startedAt
    }
}

/// One file to fetch: from where (with the token in a header) to which name in the book's folder.
public struct DownloadJob: Sendable, Equatable {
    public let bookID: String
    public let url: URL
    public let fileName: String
}

/// Starts and cancels the actual transfers. The app's is a background URLSession.
public protocol FileFetcher: Sendable {
    func start(_ jobs: [DownloadJob], token: String) async
    func cancel(bookID: String) async
}

extension ABSClient {
    /// Each track's download URL: the item file route, which needs the download permission.
    public func downloadJobs(for book: Book) -> [DownloadJob] {
        book.tracks.compactMap { track in
            guard let path = track.contentUrl else { return nil }
            let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
            return DownloadJob(bookID: book.id, url: server.endpoint(trimmed + "/download"),
                               fileName: "track-\(track.index).\(track.fileExtension)")
        }
    }

    /// The current access token, for a transfer that runs outside this client.
    public func currentToken() async throws -> String {
        try await keeperToken()
    }

    /// Sends listening done offline. The server keeps whichever place is newer.
    public func sendLocal(_ session: LocalSession) async throws {
        _ = try await post("api/session/local", json: session)
    }
}

/// What the library and the book screen show about a download.
public enum DownloadState: Equatable, Sendable {
    case none
    case downloading(Double)
    case downloaded
    case failed(String)
}

/// Downloads: start, follow, finish, delete. A book counts as downloaded only once its manifest
/// is written, after every file has arrived. What is under way lives on disk as a plan, not in
/// memory, so it survives Unfold being closed while the system downloads.
@MainActor
@Observable
public final class DownloadsModel {
    public private(set) var states: [String: DownloadState] = [:]
    public private(set) var downloaded: [DownloadedBook] = []

    private let store: DownloadStore
    private let fetcher: any FileFetcher

    public init(store: DownloadStore, fetcher: any FileFetcher) {
        self.store = store
        self.fetcher = fetcher
        reload()
    }

    /// Reads what is on the phone again, after the folder changed underneath (another account).
    public func reload() {
        states = [:]
        refresh()
        for plan in store.plans() where states[plan.id] == nil {
            states[plan.id] = .downloading(fraction(plan, extra: 0))
        }
    }

    public func state(of bookID: String) -> DownloadState { states[bookID] ?? .none }

    public func isDownloaded(_ bookID: String) -> Bool { state(of: bookID) == .downloaded }

    public func download(_ book: Book, client: ABSClient) async {
        let jobs = client.downloadJobs(for: book)
        guard !jobs.isEmpty, jobs.count == book.tracks.count else {
            states[book.id] = .failed("This book has no files to download.")
            return
        }
        let files = zip(book.tracks, jobs).map { DownloadedBook.File(track: $0, name: $1.fileName) }
        let plan = DownloadedBook(id: book.id, title: book.title, author: book.author, duration: book.duration,
                                  chapters: book.chapters, files: files, downloadedAt: Date())
        do {
            let token = try await client.currentToken()
            try store.savePlan(plan)
            states[book.id] = .downloading(0)
            await fetcher.start(jobs, token: token)
            if let cover = try? await client.cover(of: book.id, width: 600) {
                try? cover.write(to: store.coverURL(for: book.id), options: .atomic)
            }
        } catch {
            try? store.delete(book.id)
            states[book.id] = .failed("Couldn't start the download.")
        }
    }

    /// The fetcher moved one file into place.
    public func fileFinished(bookID: String, fileName: String) {
        guard var plan = store.plan(bookID) else { return }
        guard store.filesPresent(plan) == plan.files.count else {
            states[bookID] = .downloading(fraction(plan, extra: 0))
            return
        }
        plan.downloadedAt = Date()
        do {
            try store.save(plan)
            refresh()
        } catch {
            fileFailed(bookID: bookID, reason: "Couldn't save the download.")
        }
    }

    /// Progress within the file still coming, so the bar moves during a long file.
    public func fileProgress(bookID: String, fraction part: Double) {
        guard let plan = store.plan(bookID) else { return }
        states[bookID] = .downloading(fraction(plan, extra: min(max(part, 0), 1)))
    }

    public func fileFailed(bookID: String, reason: String) {
        guard store.plan(bookID) != nil else { return }
        try? store.delete(bookID)
        states[bookID] = .failed(reason)
        let fetcher = self.fetcher
        Task { await fetcher.cancel(bookID: bookID) }
    }

    public func cancel(_ bookID: String) async {
        await fetcher.cancel(bookID: bookID)
        try? store.delete(bookID)
        states[bookID] = DownloadState.none
    }

    public func delete(_ bookID: String) {
        try? store.delete(bookID)
        refresh()
        states[bookID] = DownloadState.none
    }

    private func fraction(_ plan: DownloadedBook, extra: Double) -> Double {
        guard !plan.files.isEmpty else { return 0 }
        return min(1, (Double(store.filesPresent(plan)) + extra) / Double(plan.files.count))
    }

    private func refresh() {
        downloaded = store.all()
        for book in downloaded { states[book.id] = .downloaded }
    }
}
