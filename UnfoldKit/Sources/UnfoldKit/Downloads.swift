import Foundation
import Observation

/// A downloaded book as it sits on the phone: enough to play it with no connection.
public struct DownloadedBook: Codable, Sendable, Equatable, Identifiable {
    public struct File: Codable, Sendable, Equatable {
        public let track: AudioTrack
        public let name: String
    }

    public let id: String
    @BookTitle public var title: String
    public let author: String
    public let duration: Double
    public let chapters: [Chapter]
    public let files: [File]
    public var downloadedAt: Date
    /// What the server said its audio takes, in bytes. Older downloads don't have it.
    public var size: Int64?
    /// The series it is in. Nil when an older Unfold downloaded it and the server wasn't asked since.
    public var series: [SeriesPlace]?
    /// Its narrators in one line. Nil for an older download, as above.
    public var narrator: String?
    /// What comes with it beside the audio. Its PDFs come too, and a book with audio is complete without them. Nil for
    /// an older download, as above.
    public var extras: [BookFile]?

    public var kind: BookKind { BookKind(hasAudio: !files.isEmpty, hasPDF: extras?.contains(where: \.isPDF) == true) }

    /// The files it is not complete without, by name: its audio, or the PDFs where there is nothing else.
    var needed: [String] { kind == .pdf ? (extras ?? []).filter(\.isPDF).map(\.fileName) : files.map(\.name) }

    /// How the library shows it when the server can't be reached. When it was added there is not known here: the
    /// download stands in for that.
    public var summary: BookSummary {
        BookSummary(id: id, title: title, author: author, duration: duration, addedAt: downloadedAt.timeIntervalSince1970 * 1000,
                    seriesName: (series ?? []).map { place in place.number.map { "\(place.name) #\($0)" } ?? place.name }.joined(separator: ", "),
                    narrator: narrator ?? "", isPlayable: kind != .pdf, isPDF: kind == .pdf, hasEbook: extras?.isEmpty == false)
    }
}

/// The folder downloads live in: one folder per book, with a manifest that says it is complete,
/// and the listening the server is still missing.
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

    /// Always right in the book's folder, whatever the name is.
    public func fileURL(for bookID: String, name: String) -> URL {
        folder(for: bookID).appending(path: Self.safe(name, isFile: true), directoryHint: .notDirectory)
    }

    /// The cover saved with a download, so the library looks the same with no connection.
    public func coverURL(for bookID: String) -> URL {
        folder(for: bookID).appending(path: "cover.jpg", directoryHint: .notDirectory)
    }

    /// The room a book's audio and PDFs take, in bytes.
    public func size(of book: DownloadedBook) -> Int {
        (book.files.map(\.name) + (book.extras ?? []).map(\.fileName)).reduce(0) { total, name in
            total + ((try? fileURL(for: book.id, name: name).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    public func book(_ id: String) -> DownloadedBook? {
        guard let data = try? Data(contentsOf: folder(for: id).appending(path: "manifest.json")),
              let book = try? JSONDecoder().decode(DownloadedBook.self, from: data),
              missingFiles(of: book).isEmpty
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
    /// Files already here for an `old` plan stay when they are the same in the new one.
    public func savePlan(_ book: DownloadedBook, replacing old: DownloadedBook? = nil) throws {
        for file in book.files where old?.files.contains(file) != true {
            try? FileManager.default.removeItem(at: fileURL(for: book.id, name: file.name))
        }
        removeOldExtras(old?.extras, new: book)
        try write(book, as: "plan.json")
    }

    /// Takes away the files the server has changed or no longer has.
    func removeOldExtras(_ old: [BookFile]?, new book: DownloadedBook) {
        for file in old ?? [] where book.extras?.contains(file) != true {
            try? FileManager.default.removeItem(at: fileURL(for: book.id, name: file.fileName))
        }
    }

    public func plan(_ id: String) -> DownloadedBook? {
        guard let data = try? Data(contentsOf: folder(for: id).appending(path: "plan.json")) else { return nil }
        return try? JSONDecoder().decode(DownloadedBook.self, from: data)
    }

    public func plans() -> [DownloadedBook] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { plan($0.lastPathComponent) }
    }

    /// The person paused a download. Kept with it, so it stays paused when Unfold opens again.
    func isPaused(_ id: String) -> Bool { FileManager.default.fileExists(atPath: pauseURL(id).path(percentEncoded: false)) }

    func setPaused(_ isPaused: Bool, _ id: String) {
        if isPaused { try? Data().write(to: pauseURL(id)) } else { try? FileManager.default.removeItem(at: pauseURL(id)) }
    }

    private func pauseURL(_ id: String) -> URL { folder(for: id).appending(path: "paused", directoryHint: .notDirectory) }

    /// The names of a book's files that are not on the device.
    func missingFiles(of book: DownloadedBook) -> Set<String> {
        Set(book.needed.filter {
            !FileManager.default.fileExists(atPath: fileURL(for: book.id, name: $0).path(percentEncoded: false))
        })
    }

    private func write(_ book: DownloadedBook, as name: String) throws {
        try FileManager.default.createDirectory(at: folder(for: book.id), withIntermediateDirectories: true)
        try JSONEncoder().encode(book).write(to: folder(for: book.id).appending(path: name), options: .atomic)
    }

    public func delete(_ bookID: String) throws {
        let folder = folder(for: bookID)
        if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) { try FileManager.default.removeItem(at: folder) }
    }

    /// Ids come from the server; keep them to one plain path segment. A file's name has its dots, but for one at its
    /// beginning.
    static func safe(_ id: String, isFile: Bool = false) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: isFile && !id.hasPrefix(".") ? "-_." : "-_"))
        let cleaned = String(id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? "_" : cleaned
    }

    /// Whose downloads and listening these are.
    public var owner: String? { try? String(contentsOf: ownerURL, encoding: .utf8) }

    private var ownerURL: URL { root.appending(path: "owner.txt") }

    /// Downloads belong to one account. Signing in as someone else clears them; signing back in as
    /// the same person keeps them. Listening is never cleared: each person's waits for them.
    public func claim(for owner: String) {
        if let previous = self.owner, previous != owner {
            for item in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            where item.lastPathComponent != Self.listeningFolder {
                try? FileManager.default.removeItem(at: item)
            }
        }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? Data(owner.utf8).write(to: ownerURL, options: .atomic)
    }
}

/// Listening the server did not get as it happened, sent with POST /api/session/local.
/// The `play_local_` prefix is how the server knows it came from a phone.
public struct LocalSession: Codable, Sendable, Equatable {
    public let id: String
    public let libraryItemId: String
    @BookTitle public var displayTitle: String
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
        _displayTitle = BookTitle(wrappedValue: displayTitle)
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
    public var network = DownloadNetwork.any
}

/// Which connections a download may use.
public enum DownloadNetwork: Sendable {
    /// Any there is, for a download the person asked for.
    case any
    /// Mobile data too, but nothing in Low Data Mode.
    case notLowData
    /// Neither mobile data and personal hotspots, nor anything in Low Data Mode.
    case notMobile
}

/// One file of one book.
public struct DownloadFile: Sendable, Hashable {
    public let bookID: String
    public let fileName: String

    public init(bookID: String, fileName: String) {
        self.bookID = bookID
        self.fileName = fileName
    }
}

/// Starts and cancels the actual transfers. The app's is a background URLSession.
public protocol FileFetcher: Sendable {
    /// Starts these, except those already on their way.
    func start(_ jobs: [DownloadJob], token: String) async
    func cancel(bookID: String) async
    /// Holds a book's transfers where they are, or lets them go on.
    func setPaused(_ isPaused: Bool, bookID: String) async
    /// The book whose transfers go before the others, those to come too. It is a wish: the system and
    /// the server decide.
    func setFirst(_ bookID: String?) async
    /// What is on its way now. The system can drop a transfer without a word.
    func underway() async -> Set<DownloadFile>
}

/// Why a file did not arrive.
public enum DownloadProblem: Error, Equatable, Sendable {
    /// The token it was asked for with has run out; they last an hour by default.
    case oldToken(String)
    case server(Int)
    case stopped
    case diskFull
    case couldNotSave
    case otherAddress

    /// Nil when the answer is the file. A transfer that was picked up again partway answers 206.
    public init?(status: Int, token: String?) {
        switch status {
        case 200, 206: return nil
        case 401 where token != nil: self = .oldToken(token ?? "")
        default: self = .server(status)
        }
    }

    /// Nil when Unfold cancelled it itself; when the system did, the error gives its reason.
    public init?(_ error: any Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled,
           error.userInfo[NSURLErrorBackgroundTaskCancelledReasonKey] == nil { return nil }
        self = Self.isDiskFull(error) ? .diskFull : .stopped
    }

    /// The same for a file that arrived and could not be put in its place.
    public init(saving error: any Error) {
        self = Self.isDiskFull(error as NSError) ? .diskFull : .couldNotSave
    }

    private static func isDiskFull(_ error: NSError) -> Bool {
        switch (error.domain, error.code) {
        case (NSPOSIXErrorDomain, Int(ENOSPC)), (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError),
             (NSURLErrorDomain, NSURLErrorCannotWriteToFile), (NSURLErrorDomain, NSURLErrorCannotCreateFile): return true
        default: return (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(isDiskFull) ?? false
        }
    }

    /// Whether the same file may well come if asked for again.
    var mayPass: Bool {
        switch self {
        case .oldToken, .stopped: true
        case .server(let status): status >= 500 || status == 408 || status == 429
        case .diskFull, .couldNotSave, .otherAddress: false
        }
    }

    var reason: String {
        switch self {
        case .oldToken, .server(401): "Sign in again to download."
        case .server(403): "This account isn't allowed to download. An admin can turn on downloads for it."
        case .server: "The server couldn't send this book."
        case .stopped: "The download stopped. Try again with a connection."
        case .diskFull: "There isn't enough space on this device. Make some room, then try again."
        case .couldNotSave: "Couldn't save the download."
        case .otherAddress: "The server sent this download to another address."
        }
    }
}

extension ABSClient {
    /// The item file route for one track, which needs the download permission.
    func downloadJob(for track: AudioTrack, of bookID: String) -> DownloadJob? {
        guard let path = track.contentUrl else { return nil }
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return DownloadJob(bookID: bookID, url: server.endpoint(trimmed + "/download"),
                           fileName: "track-\(track.index).\(track.fileExtension)")
    }

    public func downloadJobs(for book: Book) -> [DownloadJob] {
        book.tracks.compactMap { downloadJob(for: $0, of: book.id) }
    }

    /// The current access token, for a transfer that runs outside this client.
    public func currentToken() async throws -> String {
        try await keeperToken()
    }

    /// A token to use in place of one the server refused.
    func token(replacing old: String) async throws -> String {
        try await keeperRefresh(after: old)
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
/// is written, after every file has arrived. What is under way lives on disk as a plan, so it
/// survives Unfold being closed while the system downloads. Files that arrived are kept whatever
/// happens to the others, until the person takes the download back.
@MainActor
@Observable
public final class DownloadsModel {
    public private(set) var states: [String: DownloadState] = [:]
    public private(set) var downloaded: [DownloadedBook] = []
    /// The downloads under way or given up, in the order they were asked for.
    public var coming: [DownloadedBook] { underway.values.map(\.plan).sorted { $0.downloadedAt < $1.downloadedAt } }

    public func isPaused(_ bookID: String) -> Bool { underway[bookID]?.isPaused ?? false }

    /// Set by `AheadDownloads`: which connections a book may use, and what to do when the person asks
    /// for a book, takes one back, or a download ends either way.
    @ObservationIgnored var network: ((String) -> DownloadNetwork)?
    @ObservationIgnored var onAsked: ((String) -> Void)?
    @ObservationIgnored var onTakenBack: ((String) -> Void)?
    @ObservationIgnored var onSettled: (() -> Void)?

    /// A download under way, as far as it has come. Progress arrives many times a second, so it is
    /// counted here and not on the disk.
    private struct Underway {
        let plan: DownloadedBook
        /// The files still to come, by name, and how much of each is here (0 to 1).
        var missing: Set<String>
        var parts: [String: Double] = [:]
        /// How often each file has been asked for again.
        var retries: [String: Int] = [:]
        /// Held by the person.
        var isPaused = false
        /// Gave up, until someone or a new start of Unfold asks again.
        var hasFailed = false

        var fraction: Double {
            let all = plan.needed.count
            return all == 0 ? 0 : min(1, (Double(all - missing.count) + parts.values.reduce(0, +)) / Double(all))
        }
    }

    private let store: DownloadStore
    private let fetcher: any FileFetcher
    private let retryAfter: Duration
    private var underway: [String: Underway] = [:]
    /// How often each PDF has been asked for again. One that can't come is left until Unfold opens the next time.
    private var pdfRetries: [DownloadFile: Int] = [:]
    /// Whose downloads these are; nil until the account is open.
    private var client: ABSClient?
    private static let mostRetries = 3

    public init(store: DownloadStore, fetcher: any FileFetcher, retryAfter: Duration = .seconds(3)) {
        self.store = store
        self.fetcher = fetcher
        self.retryAfter = retryAfter
        reload()
    }

    /// Reads what is on the phone again, after the folder changed underneath (another account).
    public func reload() {
        states = [:]
        underway = [:]
        refresh()
        for plan in store.plans() where states[plan.id] == nil { follow(plan) }
    }

    public func state(of bookID: String) -> DownloadState { states[bookID] ?? .none }

    public func isDownloaded(_ bookID: String) -> Bool { state(of: bookID) == .downloaded }

    /// The person asks for a book.
    public func download(_ book: Book, client: ABSClient) async {
        onAsked?(book.id)
        await begin(book, client: client)
    }

    /// The person asks for several books, the rest of a series say. One the server can't tell about does
    /// not hold up the others, and is told of at the end.
    public func download(_ bookIDs: [String], client: ABSClient) async throws {
        var problem: ABSError?
        for id in bookIDs where canAsk(for: id) {
            do {
                await download(try await client.book(id), client: client)
            } catch ABSError.server(let code) {
                problem = .server(code)
            }
        }
        if let problem { throw problem }
    }

    /// Neither here nor on its way.
    public func canAsk(for bookID: String) -> Bool {
        switch state(of: bookID) {
        case .none, .failed: true
        case .downloading, .downloaded: false
        }
    }

    /// The room these books take, in bytes, by the usual quality of audiobooks where the server names none.
    public static func room(for books: [BookSummary]) -> Int64 {
        books.reduce(0) { $0 + AheadDownloads.size($1.size, duration: $1.duration) }
    }

    func begin(_ book: Book, client: ABSClient) async {
        let jobs = client.downloadJobs(for: book)
        guard !jobs.isEmpty || book.kind == .pdf, jobs.count == book.tracks.count else {
            states[book.id] = .failed("This book has no files to download.")
            return
        }
        let files = zip(book.tracks, jobs).map { DownloadedBook.File(track: $0, name: $1.fileName) }
        let plan = DownloadedBook(id: book.id, title: book.title, author: book.author, duration: book.duration,
                                  chapters: book.chapters, files: files, downloadedAt: Date(), size: book.size, series: book.series, narrator: book.narrator,
                                  extras: book.extras)
        self.client = client
        do {
            try store.savePlan(plan, replacing: store.plan(book.id))
            store.setPaused(false, book.id)
        } catch {
            states[book.id] = .failed(DownloadProblem(saving: error).reason)
            return
        }
        if let progress = book.progress { store.noteServerPlaces([book.id: progress], for: store.owner ?? "") }
        follow(plan)
        await fetcher.setPaused(false, bookID: book.id)
        await fetchMissing(of: plan, client: client)
    }

    /// Asks again for the files that are neither here nor on their way: the system drops transfers
    /// when someone closes Unfold, and says nothing. Called when the account opens, with the
    /// downloads that had failed, and when Unfold comes to the front, without them.
    public func resume(with client: ABSClient, includingFailed: Bool = true) async {
        self.client = client
        for plan in underway.values.map(\.plan) {
            guard let now = underway[plan.id], !now.isPaused, includingFailed || !now.hasFailed else { continue }
            await fetchMissing(of: plan, client: client)
        }
        if includingFailed { pdfRetries = [:] }
        await learnMore(client)
        await fetchPDFs(of: downloaded, client: client)
    }

    /// Asks once for what an older Unfold downloaded books without: the series, the narrator and the PDFs.
    private func learnMore(_ client: ABSClient) async {
        for old in downloaded where old.series == nil || old.narrator == nil || old.extras == nil {
            do {
                note(try await client.book(old.id), of: old.id)
            } catch ABSError.server {
                // The server can't tell about this one; it may about the next.
            } catch {
                return
            }
        }
    }

    /// The server told of a book. One that is here gets the PDFs that came to it since.
    public func heard(of told: Book, client: ABSClient) async {
        guard let book = downloaded.first(where: { $0.id == told.id }), book.extras != told.extras else { return }
        note(told, of: told.id)
        await fetchPDFs(of: downloaded.filter { $0.id == told.id }, client: client)
    }

    private func note(_ told: Book, of id: String) {
        guard var book = store.book(id) else { return }
        let old = book.extras
        book.series = told.series
        book.narrator = told.narrator
        book.extras = told.extras
        store.removeOldExtras(old, new: book)
        try? store.save(book)
        refresh()
    }

    // MARK: The PDFs of a download

    /// Asks for the PDFs that are neither here nor on their way. They come with the audio, after it in line, and no
    /// download waits for one or fails with it.
    private func fetchPDFs(of books: [DownloadedBook], client: ABSClient) async {
        let missing = books.flatMap { book in store.missingPDFs(of: book).map { (book: book, file: $0) } }
        guard !missing.isEmpty else { return }
        let coming = await fetcher.underway()
        let jobs = missing.compactMap { book, file -> DownloadJob? in
            let name = DownloadFile(bookID: book.id, fileName: file.fileName)
            guard !coming.contains(name), pdfRetries[name, default: 0] < Self.mostRetries, wantsPDFs(book.id) else { return nil }
            return pdfJob(for: file, of: book.id, client)
        }
        guard !jobs.isEmpty, let token = try? await client.currentToken() else { return }
        await fetcher.start(jobs, token: token)
    }

    private func pdfJob(for file: BookFile, of bookID: String, _ client: ABSClient) -> DownloadJob {
        var job = client.downloadJob(for: file, of: bookID)
        job.network = network?(bookID) ?? .any
        return job
    }

    /// The book is here, or on its way and not held.
    private func wantsPDFs(_ bookID: String) -> Bool {
        underway[bookID].map { !$0.isPaused && !$0.hasFailed } ?? isDownloaded(bookID)
    }

    /// The same as for the audio, but nobody is told: the PDF can still be opened from the server.
    private func pdfFailed(_ name: DownloadFile, problem: DownloadProblem) async {
        let book = underway[name.bookID]?.plan ?? downloaded.first { $0.id == name.bookID }
        guard let file = book?.extras?.first(where: { $0.fileName == name.fileName }), wantsPDFs(name.bookID), let client else { return }
        let retries = pdfRetries[name, default: 0]
        guard problem.mayPass else { return pdfRetries[name] = Self.mostRetries }
        // With no connection it is asked for again when there is one.
        guard retries < Self.mostRetries else { return pdfRetries[name] = problem == .stopped ? 0 : retries }
        pdfRetries[name] = retries + 1
        let token: String?
        if case .oldToken(let old) = problem {
            token = try? await client.token(replacing: old)
        } else {
            try? await Task.sleep(for: retryAfter)
            token = try? await client.currentToken()
        }
        guard let token, wantsPDFs(name.bookID), self.client != nil else { return }
        await fetcher.start([pdfJob(for: file, of: name.bookID, client)], token: token)
    }

    /// Stops the PDFs still on their way to books that are here.
    private func stopPDFs(of books: [DownloadedBook]) async {
        for book in books where !store.missingPDFs(of: book).isEmpty { await fetcher.cancel(bookID: book.id) }
    }

    func setFirst(_ bookID: String?) async { await fetcher.setFirst(bookID) }

    /// The person holds a download. What is here stays.
    public func pause(_ bookID: String) async {
        guard let now = underway[bookID], !now.hasFailed, !now.isPaused else { return }
        underway[bookID]?.isPaused = true
        store.setPaused(true, bookID)
        await fetcher.setPaused(true, bookID: bookID)
        onSettled?()
    }

    /// Goes on with a download that was paused, or asks again for one that failed. The system may have
    /// dropped a transfer held for long; that file is then asked for anew.
    public func goOn(_ bookID: String) async {
        guard let now = underway[bookID], now.isPaused || now.hasFailed, let client else { return }
        underway[bookID]?.isPaused = false
        store.setPaused(false, bookID)
        await fetcher.setPaused(false, bookID: bookID)
        await fetchMissing(of: now.plan, client: client)
        onSettled?()
    }

    private func fetchMissing(of plan: DownloadedBook, client: ABSClient) async {
        // In this order: a file that arrives in between is on the disk by then.
        let coming = await fetcher.underway()
        guard underway[plan.id] != nil else { return }
        let missing = store.missingFiles(of: plan)
        underway[plan.id]?.missing = missing
        if underway[plan.id]?.hasFailed == true {
            underway[plan.id]?.hasFailed = false
            underway[plan.id]?.retries = [:]
        }
        update(plan.id)
        let jobs = plan.needed
            .filter { missing.contains($0) && !coming.contains(DownloadFile(bookID: plan.id, fileName: $0)) }
            .compactMap { job(for: $0, of: plan, client) }
        if !jobs.isEmpty {
            do {
                await fetcher.start(jobs, token: try await client.currentToken())
            } catch {
                await giveUp(plan.id, "Sign in again to download.")
                return
            }
        }
        if plan.kind != .pdf { await fetchPDFs(of: [plan], client: client) }
        let cover = store.coverURL(for: plan.id)
        if !FileManager.default.fileExists(atPath: cover.path(percentEncoded: false)),
           let picture = try? await client.cover(of: plan.id, width: 600) {
            try? picture.write(to: cover, options: .atomic)
        }
    }

    /// For one of the files the book needs.
    private func job(for name: String, of plan: DownloadedBook, _ client: ABSClient) -> DownloadJob? {
        if let pdf = plan.extras?.first(where: { $0.fileName == name }) { return pdfJob(for: pdf, of: plan.id, client) }
        var job = plan.files.first { $0.name == name }.flatMap { client.downloadJob(for: $0.track, of: plan.id) }
        job?.network = network?(plan.id) ?? .any
        return job
    }

    /// Asks for a book's missing files anew, for a change in which connections they may use. The part
    /// of a file that was here is fetched again.
    func restart(_ bookID: String) async {
        guard let now = underway[bookID], !now.hasFailed, let client else { return }
        await fetcher.cancel(bookID: bookID)
        underway[bookID]?.parts = [:]
        // One on hold asks when it goes on.
        guard !now.isPaused else { return }
        await fetchMissing(of: now.plan, client: client)
    }

    /// The bytes of the downloads under way that are not here yet.
    var stillToCome: Int64 {
        underway.values.filter { !$0.hasFailed }.reduce(0) {
            $0 + Int64(Double(AheadDownloads.size($1.plan.size ?? 0, duration: $1.plan.duration)) * (1 - $1.fraction))
        }
    }

    /// The fetcher moved one file into place.
    public func fileFinished(bookID: String, fileName: String) {
        // A PDF beside audio is just there.
        guard let now = underway[bookID], !BookFile.isOne(fileName) || now.missing.contains(fileName) else { return }
        underway[bookID]?.missing.remove(fileName)
        underway[bookID]?.parts[fileName] = nil
        update(bookID)
    }

    /// Progress within the files still coming, so the bar moves during a long file.
    public func fileProgress(bookID: String, fileName: String, fraction part: Double) {
        guard underway[bookID]?.missing.contains(fileName) == true else { return }
        underway[bookID]?.parts[fileName] = min(max(part, 0), 1)
        update(bookID)
    }

    /// One file did not arrive. It alone is asked for again, a few times, when that may help.
    public func fileFailed(bookID: String, fileName: String, problem: DownloadProblem) async {
        if BookFile.isOne(fileName), underway[bookID]?.plan.needed.contains(fileName) != true { return await pdfFailed(DownloadFile(bookID: bookID, fileName: fileName), problem: problem) }
        guard let now = underway[bookID], !now.hasFailed, now.missing.contains(fileName) else { return }
        underway[bookID]?.parts[fileName] = nil
        // A transfer held for long can run out of time. Going on asks for it again.
        guard !now.isPaused else { return }
        // With no account open yet, `resume` asks for it once there is.
        guard let client else { return }
        let retries = now.retries[fileName] ?? 0
        guard problem.mayPass, retries < Self.mostRetries, let job = job(for: fileName, of: now.plan, client) else {
            await giveUp(bookID, problem.reason)
            return
        }
        underway[bookID]?.retries[fileName] = retries + 1
        do {
            let token: String
            if case .oldToken(let old) = problem {
                token = try await client.token(replacing: old)
            } else {
                try await Task.sleep(for: retryAfter)
                token = try await client.currentToken()
            }
            guard let now = underway[bookID], !now.hasFailed, !now.isPaused, now.missing.contains(fileName) else { return }
            await fetcher.start([job], token: token)
        } catch ABSError.signedOut {
            await giveUp(bookID, "Sign in again to download.")
        } catch {
            await fileFailed(bookID: bookID, fileName: fileName, problem: .stopped)
        }
    }

    private func giveUp(_ bookID: String, _ reason: String) async {
        guard underway[bookID] != nil else { return }
        underway[bookID]?.hasFailed = true
        underway[bookID]?.parts = [:]
        states[bookID] = .failed(reason)
        await fetcher.cancel(bookID: bookID)
        onSettled?()
    }

    /// The person takes a download back.
    public func cancel(_ bookID: String) async {
        onTakenBack?(bookID)
        await discard(bookID)
    }

    func discard(_ bookID: String) async {
        underway[bookID] = nil
        await fetcher.cancel(bookID: bookID)
        try? store.delete(bookID)
        states[bookID] = DownloadState.none
    }

    /// Stops every download under way, for signing out. Finished books stay.
    public func cancelAll() async {
        client = nil
        for plan in store.plans() { await discard(plan.id) }
        await stopPDFs(of: downloaded)
    }

    /// The person removes several books, a series say: what is here and what is on its way.
    public func remove(_ bookIDs: [String]) async {
        for id in bookIDs {
            if isDownloaded(id) { delete(id) } else { await cancel(id) }
        }
    }

    /// The person removes a book from the device.
    public func delete(_ bookID: String) {
        onTakenBack?(bookID)
        takeOff(bookID)
    }

    func takeOff(_ bookID: String) {
        let coming = downloaded.filter { $0.id == bookID && !store.missingPDFs(of: $0).isEmpty }
        // Not for a book asked for again at once.
        Task { if canAsk(for: bookID) { await stopPDFs(of: coming) } }
        try? store.delete(bookID)
        refresh()
        states[bookID] = DownloadState.none
    }

    /// Counts what is on the device once; from here on the files are counted as they arrive.
    private func follow(_ plan: DownloadedBook) {
        underway[plan.id] = Underway(plan: plan, missing: store.missingFiles(of: plan), isPaused: store.isPaused(plan.id))
        update(plan.id)
    }

    /// Shows how far a download is, or finishes it when nothing is missing.
    private func update(_ bookID: String) {
        guard let now = underway[bookID] else { return }
        guard now.missing.isEmpty else {
            if !now.hasFailed { states[bookID] = .downloading(now.fraction) }
            return
        }
        var book = now.plan
        book.downloadedAt = Date()
        do {
            try store.save(book)
            underway[bookID] = nil
            refresh()
            onSettled?()
        } catch {
            underway[bookID]?.hasFailed = true
            states[bookID] = .failed(DownloadProblem(saving: error).reason)
        }
    }

    private func refresh() {
        downloaded = store.all()
        for book in downloaded { states[book.id] = .downloaded }
    }
}
