import Foundation
import Testing
@testable import UnfoldKit

/// The folder has a space in its name, as Application Support does.
func tempStore() -> DownloadStore {
    DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold Tests/\(UUID().uuidString)"))
}

private func client(_ net: FakeTransport) -> ABSClient {
    ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
              transport: net)
}

func expandedBook() async throws -> Book {
    let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("item-expanded")) }
    return try await client(net).book("x")
}

struct DownloadPlaceTests {
    /// Whatever it is called, a file lies right in the folder of its book, and the folder right in the store.
    @Test(arguments: ["../other/manifest.json", "../../escaped.mp3", "..", ".", "", "/etc/hosts", "a/../../b.mp3", "..\u{2F}x", "%2E%2E%2Fx"])
    func aFileStaysInTheFolderOfItsBook(name: String) {
        let store = tempStore(), root = store.root.standardizedFileURL.pathComponents
        for id in ["b1", name] {
            let place = store.fileURL(for: id, name: name).standardizedFileURL.pathComponents
            #expect(place.count == root.count + 2 && Array(place.prefix(root.count)) == root, "\(place)")
        }
    }

    /// The names the app gives, in downloads that are there already.
    @Test(arguments: ["track-1.mp3", "track-12.m4b", "extra-77.pdf", "extra-a_b-c.epub", "cover.jpg"])
    func itsOwnNamesStay(name: String) {
        #expect(tempStore().fileURL(for: "li_8f-3", name: name).path().hasSuffix("/li_8f-3/\(name)"))
    }
}

/// Writes a finished download straight into a store, as if every file had arrived.
func putDownloaded(_ book: Book, in store: DownloadStore) throws {
    let files = book.tracks.map { DownloadedBook.File(track: $0, name: "track-\($0.index).\($0.fileExtension)") }
    try FileManager.default.createDirectory(at: store.folder(for: book.id), withIntermediateDirectories: true)
    for file in files { try Data("audio".utf8).write(to: store.fileURL(for: book.id, name: file.name)) }
    try store.save(DownloadedBook(id: book.id, title: book.title, author: book.author, duration: book.duration,
                                  chapters: book.chapters, files: files, downloadedAt: Date()))
}

actor FakeFileFetcher: FileFetcher {
    private(set) var started: [DownloadJob] = []
    private(set) var tokens: [String] = []
    private(set) var cancelled: [String] = []
    /// What the system still has on its way.
    private var coming: Set<DownloadFile> = []

    func isBringing(_ fileNames: String..., for bookID: String) {
        coming = Set(fileNames.map { DownloadFile(bookID: bookID, fileName: $0) })
    }

    func underway() async -> Set<DownloadFile> { coming }

    func start(_ jobs: [DownloadJob], token: String) async {
        started += jobs
        tokens.append(token)
    }

    func cancel(bookID: String) async { cancelled.append(bookID) }

    private(set) var firsts: [String?] = []
    func setFirst(_ bookID: String?) async { firsts.append(bookID) }

    private(set) var held: Set<String> = []
    func setPaused(_ isPaused: Bool, bookID: String) async {
        if isPaused { held.insert(bookID) } else { held.remove(bookID) }
    }
}

final class FakeRemote: PlaybackAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var offline: Bool
    private var log: [String] = []

    init(offline: Bool) { self.offline = offline }
    var calls: [String] { lock.withLock { log } }

    func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession {
        if lock.withLock({ offline }) { throw ABSError.offline }
        lock.withLock { log.append("open") }
        return PlaybackSession(id: "remote-1", libraryItemId: bookID, displayTitle: nil, displayAuthor: nil,
                               currentTime: 12, duration: 180, audioTracks: FakePlaybackAPI.tracks)
    }

    func sync(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        lock.withLock { log.append("sync \(session.id) \(currentTime)") }
    }

    func close(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        lock.withLock { log.append("close \(session.id) \(currentTime)") }
    }

    func close(_ session: PlaybackSession) async throws {
        lock.withLock { log.append("close \(session.id)") }
    }

    func trackURL(session: PlaybackSession, track: AudioTrack) -> URL {
        URL(string: "https://books.example.com/public/session/\(session.id)/track/\(track.index)")!
    }
}

final class FakeLocalAPI: LocalSessionAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [LocalSession] = []
    var fail = false
    var sent: [LocalSession] { lock.withLock { log } }

    func sendLocal(_ session: LocalSession) async throws {
        if lock.withLock({ fail }) { throw ABSError.offline }
        lock.withLock { log.append(session) }
    }

    func place(of bookID: String) async throws -> MediaProgress? { nil }
    func markFinished(_ bookID: String, at date: Double?) async throws {}
    func markUnfinished(_ bookID: String) async throws {}
}

let testDevice = DeviceInfo(deviceId: "test-device", clientVersion: "0.1.0", model: "iPhone")

struct DownloadAPITests {
    @Test func readsEachTracksFile() async throws {
        let book = try await expandedBook()
        #expect(book.tracks.map(\.index) == [1, 2, 3])
        #expect(book.tracks.allSatisfy { $0.fileExtension == "mp3" })
        #expect(book.tracks.first?.contentUrl?.hasPrefix("/api/items/\(book.id)/file/") == true)
    }

    @Test func downloadsUseTheFileRouteWithNoTokenInTheURL() async throws {
        let book = try await expandedBook()
        let jobs = client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }).downloadJobs(for: book)
        #expect(jobs.map(\.fileName) == ["track-1.mp3", "track-2.mp3", "track-3.mp3"])
        #expect(jobs.allSatisfy { $0.url.path().hasSuffix("/download") && $0.url.query() == nil })
        #expect(jobs.first?.url.absoluteString == "https://books.example.com\(book.tracks[0].contentUrl!)/download")
    }

    @Test func sendsOfflineListeningToTheLocalRoute() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("session-local")) }
        var session = LocalSession(libraryItemId: "b1", displayTitle: "A Short Tone", displayAuthor: "Ada Example",
                                   duration: 95, startTime: 0, now: Date(timeIntervalSince1970: 1000), device: testDevice)
        session.timeListening = 30
        try await client(net).sendLocal(session)
        let request = try #require(net.requests.first)
        #expect(request.path == "/api/session/local")
        #expect(request.httpMethod == "POST")
        let body = request.bodyJSON
        #expect((body["id"] as? String)?.hasPrefix("play_local_") == true)
        #expect(body["libraryItemId"] as? String == "b1")
        #expect(body["timeListening"] as? Double == 30)
        #expect(body["startedAt"] as? Double == 1_000_000)
        #expect(body["mediaType"] as? String == "book")
        #expect(body["currentTime"] as? Double == 0)
        #expect((body["deviceInfo"] as? [String: Any])?["deviceId"] as? String == "test-device")
    }
}

struct ListeningRouteTests {
    @Test func closingWithoutAPlaceSendsNoBody() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }
        let session = PlaybackSession(id: "abc", libraryItemId: "b1", displayTitle: nil, displayAuthor: nil,
                                      currentTime: 0, duration: 99, audioTracks: [])
        try await client(net).close(session)
        #expect(net.requests.map(\.path) == ["/api/session/abc/close"])
        #expect(net.requests.first?.httpBody == nil)
    }

    @Test func markingFinishedSendsOnlyTheFlag() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }
        try await client(net).markFinished("b1", at: nil)
        let sent = try #require(net.requests.first)
        #expect(sent.path == "/api/me/progress/b1" && sent.httpMethod == "PATCH")
        #expect(sent.bodyJSON.count == 1 && sent.bodyJSON["isFinished"] as? Bool == true)
        try await client(net).markUnfinished("b1")
        let next = try #require(net.requests.last)
        #expect(next.path == "/api/me/progress/b1" && next.httpMethod == "PATCH")
        #expect(next.bodyJSON.count == 1 && next.bodyJSON["isFinished"] as? Bool == false)
        try await client(net).markFinished("b1", at: 5000)
        #expect(net.requests.last?.bodyJSON["finishedAt"] as? Double == 5000)
    }

    @Test func hidingSendsOnlyThatFlag() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }
        try await client(net).hideFromContinueListening("b1")
        let sent = try #require(net.requests.first)
        #expect(sent.path == "/api/me/progress/b1" && sent.httpMethod == "PATCH")
        #expect(sent.bodyJSON.count == 1 && sent.bodyJSON["hideFromContinueListening"] as? Bool == true)
    }

    @Test func readsThePlaceBackWithTheBook() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("item-expanded")) }
        let place = try #require(try await client(net).place(of: "b1"))
        #expect(place.lastUpdate != nil)
        #expect(net.requests.first?.path == "/api/items/b1")
    }
}

struct DownloadStoreTests {
    @Test func aBookCountsOnlyWithEveryFile() async throws {
        let store = tempStore()
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        #expect(store.book(book.id)?.files.count == 3)
        #expect(store.all().map(\.id) == [book.id])
        try FileManager.default.removeItem(at: store.fileURL(for: book.id, name: "track-2.mp3"))
        #expect(store.book(book.id) == nil)
    }

    @Test func deletesAFolder() async throws {
        let store = tempStore()
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        try store.delete(book.id)
        #expect(store.all().isEmpty)
        try store.delete(book.id)
    }

    @Test func idsStayOnePathSegment() {
        #expect(DownloadStore.safe("../../etc") == "______etc")
        #expect(DownloadStore.safe("0e2e3f90-fccd") == "0e2e3f90-fccd")
        #expect(DownloadStore.safe("") == "_")
    }

    @Test func anotherAccountClearsTheDownloads() async throws {
        let store = tempStore()
        let book = try await expandedBook()
        store.claim(for: "u1")
        try putDownloaded(book, in: store)
        store.claim(for: "u1")
        #expect(store.all().count == 1)
        store.claim(for: "u2")
        #expect(store.all().isEmpty)
    }

    @Test func placesAreNotedForTheirOwner() {
        let store = tempStore()
        store.claim(for: "u2")
        store.noteServerPlaces(["b1": MediaProgress(libraryItemId: "b1", currentTime: 42, duration: 100, isFinished: false,
                                                    lastUpdate: 1)], for: "u1")
        #expect(store.listening.lastPlace(of: "b1") == nil)
        #expect(store.listening(of: "u1").lastPlace(of: "b1")?.time == 42)
    }

    @Test func placesNotedAtOnceAreAllKept() async {
        let store = tempStore()
        await withTaskGroup { group in
            for book in 0..<100 {
                group.addTask {
                    store.noteServerPlaces(["b\(book)": MediaProgress(libraryItemId: nil, currentTime: 5, duration: 100,
                                                                      isFinished: false, lastUpdate: 1)], for: "u1")
                }
            }
        }
        #expect((0..<100).allSatisfy { store.listening(of: "u1").serverPlace(of: "b\($0)") != nil })
    }

    @Test func theNewestPlaceKnownWins() {
        let store = tempStore()
        store.claim(for: "u1")
        func told(_ time: Double, at lastUpdate: Double) {
            store.noteServerPlaces(["b1": MediaProgress(libraryItemId: "b1", currentTime: time, duration: 100, isFinished: false,
                                                        lastUpdate: lastUpdate)], for: "u1")
        }
        #expect(store.listening.lastPlace(of: "b1") == nil)
        told(42, at: 2000)
        told(7, at: 1000)
        #expect(store.listening.lastPlace(of: "b1")?.time == 42)
        told(7, at: 3000)
        #expect(store.listening.lastPlace(of: "b1")?.time == 7)
    }
}

@MainActor
struct DownloadsModelTests {
    @Test func finishesOnlyWhenEveryFileHasArrived() async throws {
        let store = tempStore()
        let fetcher = FakeFileFetcher()
        let model = DownloadsModel(store: store, fetcher: fetcher)
        let book = try await expandedBook()
        let api = client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) })

        await model.download(book, client: api)
        #expect(await fetcher.started.count == 3)
        #expect(await fetcher.tokens == ["access-1"])
        #expect(model.state(of: book.id) == .downloading(0))

        func arrive(_ name: String) throws {
            try Data("audio".utf8).write(to: store.fileURL(for: book.id, name: name))
            model.fileFinished(bookID: book.id, fileName: name)
        }
        try arrive("track-1.mp3")
        model.fileProgress(bookID: book.id, fileName: "track-2.mp3", fraction: 0.5)
        #expect(model.state(of: book.id) == .downloading(0.5))
        try arrive("track-2.mp3")
        #expect(store.book(book.id) == nil)
        #expect(DownloadsModel(store: store, fetcher: fetcher).state(of: book.id) == .downloading(2.0 / 3.0))
        try arrive("track-3.mp3")
        #expect(model.state(of: book.id) == .downloaded)
        #expect(model.isDownloaded(book.id))
        #expect(model.downloaded.map(\.id) == [book.id])
        #expect(store.book(book.id)?.chapters == book.chapters)
        #expect(store.plan(book.id) == nil)
    }

    /// Progress comes many times a second, so it must not read the disk each time.
    @Test func progressIsCountedInMemory() async throws {
        let store = tempStore()
        let model = DownloadsModel(store: store, fetcher: FakeFileFetcher())
        let book = try await expandedBook()
        await model.download(book, client: client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }))
        try store.delete(book.id)
        model.fileProgress(bookID: book.id, fileName: "track-1.mp3", fraction: 0.5)
        model.fileProgress(bookID: book.id, fileName: "track-2.mp3", fraction: 1)
        #expect(model.state(of: book.id) == .downloading(0.5))
    }

    @Test func aDownloadKeepsTheServersPlace() async throws {
        let store = tempStore()
        let book = try await expandedBook()
        let place = try #require(book.progress)
        await DownloadsModel(store: store, fetcher: FakeFileFetcher())
            .download(book, client: client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }))
        #expect(store.listening.lastPlace(of: book.id)?.time == place.currentTime)
        #expect(store.listening.lastPlace(of: book.id)?.updatedAt == place.lastUpdate)
    }

    @Test func aDownloadFinishedWhileUnfoldWasClosedCompletesOnTheNextFile() async throws {
        let store = tempStore()
        let fetcher = FakeFileFetcher()
        let book = try await expandedBook()
        await DownloadsModel(store: store, fetcher: fetcher)
            .download(book, client: client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }))
        for name in ["track-1.mp3", "track-2.mp3", "track-3.mp3"] {
            try Data("audio".utf8).write(to: store.fileURL(for: book.id, name: name))
        }
        let reopened = DownloadsModel(store: store, fetcher: fetcher)
        reopened.fileFinished(bookID: book.id, fileName: "track-3.mp3")
        #expect(reopened.isDownloaded(book.id))
    }

    @Test func cancelAndDelete() async throws {
        let store = tempStore()
        let fetcher = FakeFileFetcher()
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        let model = DownloadsModel(store: store, fetcher: fetcher)
        #expect(model.state(of: book.id) == .downloaded)
        model.delete(book.id)
        #expect(model.state(of: book.id) == DownloadState.none)
        #expect(model.downloaded.isEmpty)

        await model.download(book, client: client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }))
        await model.cancel(book.id)
        #expect(await fetcher.cancelled == [book.id])
        #expect(model.state(of: book.id) == DownloadState.none)
    }
}

/// A download of three files, whatever goes wrong with some of them.
@MainActor
struct DownloadTroubleTests {
    let store = tempStore()
    let fetcher = FakeFileFetcher()
    /// Refreshing gives access-2.
    let net = FakeTransport { request in
        HTTPResponse(status: 200, body: request.path == "/auth/refresh" ? Sample.refreshBody : Data())
    }
    var api: ABSClient { client(net) }

    private func model() -> DownloadsModel { DownloadsModel(store: store, fetcher: fetcher, retryAfter: .milliseconds(1)) }

    private func arrive(_ name: String, of book: Book, in model: DownloadsModel) throws {
        try Data("audio".utf8).write(to: store.fileURL(for: book.id, name: name))
        model.fileFinished(bookID: book.id, fileName: name)
    }

    private func names() async -> [String] { await fetcher.started.map(\.fileName) }

    /// One failed file used to delete the whole book, the finished files too.
    @Test func oneFailedFileIsAskedForAgainAndTheRestStay() async throws {
        let model = model(), book = try await expandedBook()
        await model.download(book, client: api)
        try arrive("track-1.mp3", of: book, in: model)
        await model.fileFailed(bookID: book.id, fileName: "track-2.mp3", problem: .server(502))
        #expect(await names() == ["track-1.mp3", "track-2.mp3", "track-3.mp3", "track-2.mp3"])
        #expect(await fetcher.cancelled.isEmpty)
        #expect(model.state(of: book.id) == .downloading(1.0 / 3.0))
        try arrive("track-2.mp3", of: book, in: model)
        try arrive("track-3.mp3", of: book, in: model)
        #expect(model.isDownloaded(book.id))
    }

    @Test func aTokenThatRanOutIsReplaced() async throws {
        let model = model(), book = try await expandedBook()
        await model.download(book, client: api)
        await model.fileFailed(bookID: book.id, fileName: "track-3.mp3", problem: .oldToken("access-1"))
        #expect(await fetcher.tokens == ["access-1", "access-2"])
        #expect(await names().last == "track-3.mp3")
        #expect(model.state(of: book.id) == .downloading(0))
    }

    @Test func afterThreeMoreTriesItSaysSoAndTryAgainFetchesOnlyTheRest() async throws {
        let model = model(), book = try await expandedBook()
        await model.download(book, client: api)
        try arrive("track-1.mp3", of: book, in: model)
        try arrive("track-3.mp3", of: book, in: model)
        for _ in 0..<4 { await model.fileFailed(bookID: book.id, fileName: "track-2.mp3", problem: .stopped) }
        #expect(await fetcher.started.count == 6)
        #expect(model.state(of: book.id) == .failed("The download stopped. Try again with a connection."))
        await model.resume(with: api, includingFailed: false)
        #expect(await fetcher.started.count == 6)
        await model.download(book, client: api)
        #expect(await names().dropFirst(6) == ["track-2.mp3"])
        #expect(model.state(of: book.id) == .downloading(2.0 / 3.0))
        try arrive("track-2.mp3", of: book, in: model)
        #expect(model.isDownloaded(book.id))
    }

    @Test(arguments: [(DownloadProblem.diskFull, "There isn't enough space on this device. Make some room, then try again."),
                      (.server(403), "This account isn't allowed to download. An admin can turn on downloads for it.")])
    func whatTryingAgainCannotFixIsSaidAtOnce(problem: DownloadProblem, reason: String) async throws {
        let model = model(), book = try await expandedBook()
        await model.download(book, client: api)
        try arrive("track-1.mp3", of: book, in: model)
        await model.fileFailed(bookID: book.id, fileName: "track-2.mp3", problem: problem)
        #expect(model.state(of: book.id) == .failed(reason))
        #expect(await fetcher.started.count == 3)
        #expect(await fetcher.cancelled == [book.id])
        // One that was already coming in still counts.
        try arrive("track-3.mp3", of: book, in: model)
        #expect(model.state(of: book.id) == .failed(reason))
        #expect(store.missingFiles(of: try #require(store.plan(book.id))) == ["track-2.mp3"])
    }

    /// Closing Unfold cancels its transfers, and the book said "downloading" for ever.
    @Test func whatTheSystemDroppedIsAskedForAgainOnOpening() async throws {
        let book = try await expandedBook()
        let first = model()
        await first.download(book, client: api)
        try arrive("track-1.mp3", of: book, in: first)
        await fetcher.isBringing("track-2.mp3", for: book.id)
        let reopened = model()
        await reopened.resume(with: api)
        #expect(await names().dropFirst(3) == ["track-3.mp3"])
        #expect(reopened.state(of: book.id) == .downloading(1.0 / 3.0))
    }

    @Test func aFailureBeforeTheAccountIsOpenWaitsForIt() async throws {
        let book = try await expandedBook()
        await model().download(book, client: api)
        let reopened = model()
        await reopened.fileFailed(bookID: book.id, fileName: "track-1.mp3", problem: .oldToken("access-1"))
        #expect(reopened.state(of: book.id) == .downloading(0))
        await reopened.resume(with: api)
        #expect(await fetcher.started.count == 6)
    }

    @Test func aDownloadTakenBackIsNotAskedForAgain() async throws {
        let model = model(), book = try await expandedBook()
        await model.download(book, client: api)
        async let failing: Void = model.fileFailed(bookID: book.id, fileName: "track-2.mp3", problem: .stopped)
        await Task.yield()
        await model.cancel(book.id)
        await failing
        #expect(await fetcher.started.count == 3)
        #expect(model.state(of: book.id) == DownloadState.none)
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: book.id).path(percentEncoded: false)))
    }

    @Test func aFileThatChangedOnTheServerIsFetchedAgain() async throws {
        let model = model(), book = try await expandedBook()
        await model.download(book, client: api)
        try arrive("track-1.mp3", of: book, in: model)
        await model.fileFailed(bookID: book.id, fileName: "track-2.mp3", problem: .server(404))
        let tracks = [AudioTrack(index: 1, duration: 41, mimeType: "audio/mpeg", contentUrl: "/api/items/x/file/9")] + book.tracks.dropFirst()
        let changed = Book(id: book.id, title: book.title, author: book.author, narrator: "", summary: "", duration: book.duration,
                           progress: nil, chapters: [], tracks: tracks)
        await model.download(changed, client: api)
        #expect(await fetcher.started.count == 6)
    }

    @Test func tellsWhatWentWrong() {
        #expect(DownloadProblem(status: 200, token: "a") == nil && DownloadProblem(status: 206, token: "a") == nil)
        #expect(DownloadProblem(status: 401, token: "a") == .oldToken("a"))
        #expect(DownloadProblem(status: 401, token: nil) == .server(401))
        #expect(DownloadProblem.server(401).reason.contains("Sign in"))
        #expect(DownloadProblem(status: 503, token: "a") == .server(503))
        #expect(DownloadProblem(URLError(.cancelled)) == nil)
        #expect(DownloadProblem(URLError(.cancelled, userInfo: [NSURLErrorBackgroundTaskCancelledReasonKey: 0])) == .stopped)
        #expect(DownloadProblem(URLError(.networkConnectionLost)) == .stopped)
        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        #expect(DownloadProblem(URLError(.unknown, userInfo: [NSUnderlyingErrorKey: full])) == .diskFull)
        #expect(DownloadProblem(saving: CocoaError(.fileWriteOutOfSpace)) == .diskFull)
        #expect(DownloadProblem(saving: CocoaError(.fileNoSuchFile)) == .couldNotSave)
    }
}

@MainActor
struct SignOutTests {
    @Test func cancelAllStopsWhatIsUnderWayAndKeepsFinishedBooks() async throws {
        let store = tempStore()
        let fetcher = FakeFileFetcher()
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        try store.savePlan(DownloadedBook(id: "b2", title: "Three Parts", author: "Ben Example", duration: 60, chapters: [],
                                          files: [.init(track: AudioTrack(index: 1, duration: 60), name: "track-1.mp3")],
                                          downloadedAt: Date()))
        let model = DownloadsModel(store: store, fetcher: fetcher)
        await model.cancelAll()
        #expect(await fetcher.cancelled == ["b2"])
        #expect(store.plans().isEmpty)
        #expect(model.isDownloaded(book.id))
    }
}

struct DownloadSizeTests {
    @Test func aDownloadTakesTheRoomOfItsFiles() async throws {
        let store = tempStore()
        try putDownloaded(try await expandedBook(), in: store)
        let book = try #require(store.all().first)
        #expect(book.files.count == 3 && store.size(of: book) == 3 * "audio".utf8.count)
    }
}

struct OfflinePlaybackTests {
    @Test func withAConnectionTheServerGetsTheSessionAndThePhonePlaysItsCopy() async throws {
        let store = tempStore()
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        let remote = FakeRemote(offline: false)
        let playback = OfflinePlayback(remote: remote, local: FakeLocalAPI(), store: store)
        let session = try await playback.openSession(for: book.id, device: testDevice)
        #expect(session.id == "remote-1")
        #expect(playback.trackURLs(of: session)[0].isFileURL)
        await playback.record(session, at: 20, heard: 8)
        #expect(store.listening.records().map(\.unsent) == [8])
        try await playback.sync(session)
        #expect(remote.calls == ["open", "sync remote-1 20.0"])
        #expect(store.listening.records().isEmpty)
        #expect(store.listening.lastPlace(of: book.id)?.time == 20)
    }

    @Test func aBookThatIsntDownloadedStreams() async throws {
        let playback = OfflinePlayback(remote: FakeRemote(offline: false), local: FakeLocalAPI(), store: tempStore())
        let session = try await playback.openSession(for: "b1", device: testDevice)
        #expect(!playback.trackURLs(of: session)[0].isFileURL)
    }

    @Test func withNoConnectionADownloadedBookPlaysAndKeepsItsListening() async throws {
        let store = tempStore()
        store.claim(for: "u1")
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        store.noteServerPlaces([book.id: MediaProgress(libraryItemId: book.id, currentTime: 61.5, duration: 180, isFinished: false,
                                                       lastUpdate: 1_000_000)], for: "u1")
        let local = FakeLocalAPI()
        let playback = OfflinePlayback(remote: FakeRemote(offline: true), local: local, store: store,
                                       now: { Date(timeIntervalSince1970: 2000) })
        let session = try await playback.openSession(for: book.id, device: testDevice)
        #expect(session.id.hasPrefix("play_local_"))
        #expect(session.currentTime == 61.5)
        #expect(session.chapters == book.chapters)
        #expect(playback.trackURLs(of: session)[2] ==
                store.fileURL(for: book.id, name: "track-3.mp3"))

        local.fail = true
        await playback.record(session, at: 76.5, heard: 15)
        await playback.record(session, at: 80, heard: 3.5)
        await playback.close(session)
        await playback.closed()
        let waiting = store.listening.records()
        #expect(waiting.count == 1)
        #expect(waiting.first?.session.timeListening == 18.5)
        #expect(waiting.first?.session.currentTime == 80)
        #expect(waiting.first?.session.updatedAt == 2_000_000)

        #expect(await playback.sendPending() == 0)
        #expect(store.listening.records().count == 1)
        local.fail = false
        #expect(await playback.sendPending() == 1)
        #expect(local.sent.first?.id == session.id)
        #expect(store.listening.records().isEmpty)
    }

    @Test func withNoConnectionABookThatIsntDownloadedSaysSo() async {
        let playback = OfflinePlayback(remote: FakeRemote(offline: true), local: FakeLocalAPI(), store: tempStore())
        await #expect(throws: ABSError.offline) { try await playback.openSession(for: "b1", device: testDevice) }
    }

    @Test func anEndedOfflinePlayWithNothingHeardIsDropped() async throws {
        let store = tempStore()
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        let local = FakeLocalAPI()
        let playback = OfflinePlayback(remote: FakeRemote(offline: true), local: local, store: store)
        let session = try await playback.openSession(for: book.id, device: testDevice)
        await playback.close(session)
        await playback.closed()
        #expect(await playback.sendPending() == 0)
        #expect(local.sent.isEmpty)
        #expect(store.listening.records().isEmpty)
    }
}

@MainActor
struct OfflinePlayerTests {
    @Test func aBookThatIsntDownloadedSaysWhyItWontPlay() async {
        let playback = OfflinePlayback(remote: FakeRemote(offline: true), local: FakeLocalAPI(), store: tempStore())
        let player = Player(api: playback, engine: FakeAudioEngine(), device: testDevice)
        await player.play("b1")
        #expect(player.failure == "No connection. Downloaded books play without one.")
        #expect(player.session == nil)
    }

    @Test func aDownloadedBookPlaysFromThePhone() async throws {
        let store = tempStore()
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        let engine = FakeAudioEngine()
        let player = Player(api: OfflinePlayback(remote: FakeRemote(offline: true), local: FakeLocalAPI(), store: store),
                            engine: engine, device: testDevice)
        await player.play(book.id)
        #expect(player.isPlaying)
        #expect(engine.loaded.count == 3 && engine.loaded.allSatisfy(\.isFileURL))
    }
}
