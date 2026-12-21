import Foundation
import Testing
@testable import UnfoldKit

private func tempStore() -> DownloadStore {
    DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "unfold-\(UUID().uuidString)"))
}

private func client(_ net: FakeTransport) -> ABSClient {
    ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
              transport: net)
}

private func expandedBook() async throws -> Book {
    let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("item-expanded")) }
    return try await client(net).book("x")
}

/// Writes a finished download straight into a store, as if every file had arrived.
private func putDownloaded(_ book: Book, in store: DownloadStore) throws {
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

    func start(_ jobs: [DownloadJob], token: String) async {
        started += jobs
        tokens.append(token)
    }

    func cancel(bookID: String) async { cancelled.append(bookID) }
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
        #expect((body["deviceInfo"] as? [String: Any])?["deviceId"] as? String == "test-device")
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
        store.claim(for: "books.example.com|u1")
        try putDownloaded(book, in: store)
        store.claim(for: "books.example.com|u1")
        #expect(store.all().count == 1)
        store.claim(for: "books.example.com|u2")
        #expect(store.all().isEmpty)
        #expect(store.pendingSessions().isEmpty)
    }

    @Test func remembersTheLastPlace() {
        let store = tempStore()
        #expect(store.position(of: "b1") == nil)
        store.setPosition(42, of: "b1")
        store.setPosition(7, of: "b2")
        #expect(store.position(of: "b1") == 42)
        #expect(store.position(of: "b2") == 7)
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
        model.fileProgress(bookID: book.id, fraction: 0.5)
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

    @Test func aFailedFileLeavesNothingBehind() async throws {
        let store = tempStore()
        let fetcher = FakeFileFetcher()
        let model = DownloadsModel(store: store, fetcher: fetcher)
        let book = try await expandedBook()
        await model.download(book, client: client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }))
        try Data("audio".utf8).write(to: store.fileURL(for: book.id, name: "track-1.mp3"))
        model.fileFinished(bookID: book.id, fileName: "track-1.mp3")
        model.fileFailed(bookID: book.id, reason: "The download stopped.")
        #expect(model.state(of: book.id) == .failed("The download stopped."))
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: book.id).path()))
        model.fileFinished(bookID: book.id, fileName: "track-2.mp3")
        #expect(model.state(of: book.id) == .failed("The download stopped."))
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

struct OfflinePlaybackTests {
    @Test func withAConnectionTheServerGetsTheSessionAndThePhonePlaysItsCopy() async throws {
        let store = tempStore()
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        let remote = FakeRemote(offline: false)
        let playback = OfflinePlayback(remote: remote, local: FakeLocalAPI(), store: store)
        let session = try await playback.openSession(for: book.id, device: testDevice)
        #expect(session.id == "remote-1")
        #expect(playback.trackURL(session: session, track: session.audioTracks[0]).isFileURL)
        try await playback.sync(session, currentTime: 20, timeListened: 8)
        #expect(remote.calls == ["open", "sync remote-1 20.0"])
        #expect(store.position(of: book.id) == 20)
    }

    @Test func aBookThatIsntDownloadedStreams() async throws {
        let playback = OfflinePlayback(remote: FakeRemote(offline: false), local: FakeLocalAPI(), store: tempStore())
        let session = try await playback.openSession(for: "b1", device: testDevice)
        #expect(!playback.trackURL(session: session, track: session.audioTracks[0]).isFileURL)
    }

    @Test func withNoConnectionADownloadedBookPlaysAndKeepsItsListening() async throws {
        let store = tempStore()
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        store.setPosition(61.5, of: book.id)
        let local = FakeLocalAPI()
        let playback = OfflinePlayback(remote: FakeRemote(offline: true), local: local, store: store,
                                       now: { Date(timeIntervalSince1970: 2000) })
        let session = try await playback.openSession(for: book.id, device: testDevice)
        #expect(session.id.hasPrefix("play_local_"))
        #expect(session.currentTime == 61.5)
        #expect(session.chapters == book.chapters)
        #expect(playback.trackURL(session: session, track: session.audioTracks[2]) ==
                store.fileURL(for: book.id, name: "track-3.mp3"))

        try await playback.sync(session, currentTime: 76.5, timeListened: 15)
        try await playback.close(session, currentTime: 80, timeListened: 3.5)
        let pending = store.pendingSessions()
        #expect(pending.count == 1)
        #expect(pending.first?.timeListening == 18.5)
        #expect(pending.first?.currentTime == 80)
        #expect(pending.first?.updatedAt == 2_000_000)

        local.fail = true
        #expect(await playback.sendPending() == 0)
        #expect(await playback.pendingCount() == 1)
        local.fail = false
        #expect(await playback.sendPending() == 1)
        #expect(local.sent.first?.id == session.id)
        #expect(await playback.pendingCount() == 0)
    }

    @Test func withNoConnectionABookThatIsntDownloadedSaysSo() async {
        let playback = OfflinePlayback(remote: FakeRemote(offline: true), local: FakeLocalAPI(), store: tempStore())
        await #expect(throws: ABSError.offline) { try await playback.openSession(for: "b1", device: testDevice) }
    }

    @Test func anOfflineSessionWithNoListeningIsDropped() async throws {
        let store = tempStore()
        let book = try await expandedBook()
        try putDownloaded(book, in: store)
        let local = FakeLocalAPI()
        let playback = OfflinePlayback(remote: FakeRemote(offline: true), local: local, store: store)
        _ = try await playback.openSession(for: book.id, device: testDevice)
        #expect(await playback.sendPending() == 0)
        #expect(local.sent.isEmpty)
        #expect(await playback.pendingCount() == 0)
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
