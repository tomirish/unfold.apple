import CarPlay
import Foundation
import Testing
@testable import Unfold
@testable import UnfoldKit

/// "16 h 10 min left" with the spaces that don't break in its time, as `DurationText` writes it.
func hard(_ words: String) -> String {
    words.replacing(/(\d) (h|min|m)\b/) { "\($0.1)\u{a0}\($0.2)" }.replacing(/h (\d)/) { "h\u{a0}\($0.1)" }
}

/// A small server: one book, one session, the place it was last told, and sign-in answers a test can change.
final class SmallServer: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [URLRequest] = []
    private var place = 5000.0
    private var refusing = false
    private var hanging = false
    private var failing = false
    private var unreachable = false
    private var validToken = "access-1"
    private var picture: Data?

    var requests: [URLRequest] { lock.withLock { log } }
    func count(_ suffix: String) -> Int { requests.filter { $0.url?.path().hasSuffix(suffix) == true }.count }
    var savedPlace: Double { lock.withLock { place } }
    /// Every token is refused, and so is every refresh.
    func refuseSignIn() { lock.withLock { refusing = true } }
    /// Only this token works from now on.
    func accept(_ token: String) {
        lock.withLock {
            validToken = token
            refusing = false
        }
    }
    /// Listening calls never answer.
    func hang() { lock.withLock { hanging = true } }
    /// Library calls answer 502.
    func failLibrary(_ fails: Bool = true) { lock.withLock { failing = fails } }
    /// Every book's. Without one there is none to be had.
    var cover: Data? {
        get { lock.withLock { picture } }
        set { lock.withLock { picture = newValue } }
    }
    /// Nothing gets through.
    func loseSignal(_ lost: Bool = true) { lock.withLock { unreachable = lost } }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let path = request.url?.path() ?? ""
        let (refuses, hangs, fails, token) = lock.withLock {
            log.append(request)
            return (refusing, hanging, failing, validToken)
        }
        if lock.withLock({ unreachable }) { throw URLError(.notConnectedToInternet) }
        func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
        if path == "/status" { return ok(#"{"app":"audiobookshelf","serverVersion":"2.39.0","authMethods":["local"]}"#) }
        if path == "/logout" { return ok("{}") }
        if path == "/auth/refresh" { return HTTPResponse(status: refuses ? 401 : 500, body: Data()) }
        if hangs, path.contains("/session/") {
            while true { try await Task.sleep(for: .seconds(60)) }
        }
        guard !refuses, request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)" else {
            return HTTPResponse(status: 401, body: Data())
        }
        if fails { return HTTPResponse(status: 502, body: Data()) }
        if path.hasSuffix("/play") {
            let id = path.split(separator: "/").dropLast().last ?? ""
            return ok(#"{"id":"s-\#(id)","libraryItemId":"\#(id)","displayTitle":"\#(id == "b1" ? "Three Parts" : "Another Book")","currentTime":\#(savedPlace),"duration":36000,"audioTracks":[{"index":1,"duration":36000}]}"#)
        }
        if path.hasSuffix("/sync") || path.hasSuffix("/close") {
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            if let now = body?["currentTime"] as? Double { lock.withLock { place = now } }
            return ok("{}")
        }
        if path.hasSuffix("/cover"), let cover { return HTTPResponse(status: 200, body: cover) }
        if path == "/api/session/local" { return ok("{}") }
        if path == "/api/libraries" { return ok(#"{"libraries":[{"id":"lib","name":"Audiobooks","mediaType":"book"}]}"#) }
        let item = #"{"id":"b1","media":{"metadata":{"title":"Three Parts","authorName":"Ben Example"},"duration":36000}}"#
        if path.hasSuffix("/items") { return ok(#"{"results":[\#(item)],"total":1}"#) }
        if path.hasSuffix("/items-in-progress") { return ok(#"{"libraryItems":[\#(item)]}"#) }
        if path == "/api/me" {
            return ok(#"{"mediaProgress":[{"libraryItemId":"b1","currentTime":\#(savedPlace),"duration":36000,"isFinished":false}],"bookmarks":[]}"#)
        }
        if path == "/api/items/b1" { return ok(item) }
        if path == "/api/items/b2" { return ok(#"{"id":"b2","media":{"metadata":{"title":"Another Book"},"duration":36000}}"#) }
        return HTTPResponse(status: 404, body: Data())
    }
}

@MainActor
final class SilentEngine: AudioEngine {
    var onEvent: ((AudioEngineEvent) -> Void)?
    private var place = TrackPosition(track: 0, offset: 0)
    var position: TrackPosition? { place }
    var state: AudioEngineState { isPlaying ? .playing : .paused }
    private(set) var isPlaying = false
    private(set) var pauses = 0
    func load(_ tracks: [URL], at start: TrackPosition) { place = start }
    func play() { isPlaying = true }
    func pause() {
        isPlaying = false
        pauses += 1
    }
    func seek(to new: TrackPosition) { place = new }
    func setRate(_ rate: Double) {}
    func setVoiceBoost(_ isOn: Bool) {}
    func setVolume(_ volume: Double, over seconds: Double) {}
    /// The audio has reached this many seconds.
    func reach(_ seconds: Double) { place.offset = seconds }
}

private final class PickyStore: SecretStore, @unchecked Sendable {
    func load() throws -> Credentials? { nil }
    func save(_ credentials: Credentials) throws { throw KeychainError(status: errSecMissingEntitlement) }
    func delete() throws {}
}

/// A Keychain before the first unlock.
final class LockedStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var locked = true
    func unlock() { lock.withLock { locked = false } }
    func load() throws -> Credentials? {
        if lock.withLock({ locked }) { throw SecretsLocked() }
        return person()
    }
    func save(_ credentials: Credentials) throws {}
    func delete() throws {}
}

func person(_ id: String = "u1", access: String = "access-1") -> Credentials {
    Credentials(server: try! ServerAddress(parsing: "books.example.com"), userID: id, username: id == "u1" ? "demo" : "second",
                isAdmin: false, accessToken: access, refreshToken: "refresh-\(id)")
}

@MainActor
struct AccountAppTests {
    private let server = SmallServer()

    private func world(_ store: any SecretStore) -> (AppModel, () -> [SilentEngine]) {
        final class Made { var engines: [SilentEngine] = [] }
        let made = Made()
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)")
        let app = AppModel(store: store, transport: server, downloadStore: DownloadStore(root: folder)) {
            let engine = SilentEngine()
            made.engines.append(engine)
            return engine
        }
        return (app, { made.engines })
    }

    private func wait(_ seconds: Double = 8, until done: () -> Bool) async {
        let end = ContinuousClock.now + .seconds(seconds)
        while !done(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func aSecondWindowKeepsThePlayer() async throws {
        let (app, engines) = world(InMemorySecretStore(person()))
        await app.start()
        let player = try #require(app.player)
        await player.play("b1")
        let engine = try #require(engines().first)
        engine.reach(5010)
        await app.start()
        #expect(app.player === player)
        #expect(engines().count == 1 && engine.isPlaying && engine.pauses == 0)
        engine.reach(5030)
        await app.player?.pause()
        #expect(server.count("/play") == 1)
        #expect(server.savedPlace == 5030)
    }

    /// The small bar above the tabs: the last book heard until one is loaded, then the one loaded.
    @Test func theCurrentBookIsTheOneLoadedOrTheLastOneHeard() async throws {
        let (app, engines) = world(InMemorySecretStore(person()))
        await app.start()
        let player = try #require(app.player), library = try #require(app.library)
        #expect(CurrentBook(player: player, library: library) == nil)
        await library.load()
        let last = try #require(CurrentBook(player: player, library: library))
        #expect(last.id == "b1" && last.title == "Three Parts" && last.left == hard("8 h 37 min left") && last.line == hard("13% · 8 h 37 min left"))
        #expect(abs(last.heard - 5000.0 / 36000) < 0.001)
        await player.play("b1")
        // A test that was stopped may have left another one for this book.
        player.setSpeed(1)
        engines().first?.reach(18000)
        await wait { player.elapsed == 18000 }
        let loaded = try #require(CurrentBook(player: player, library: library))
        #expect(loaded.left == hard("5 h left") && loaded.line == hard("50% · 5 h left") && loaded.heard == 0.5)
        await player.stop()
    }

    @Test func aWindowOpenedWhileAnotherStartsWaitsForTheSameStart() async {
        let (app, engines) = world(InMemorySecretStore(person()))
        async let one: Void = app.start()
        async let two: Void = app.start()
        _ = await (one, two)
        #expect(app.library != nil && engines().count == 1)
    }

    @Test func aRefusedSignInKeepsTheBookPlaying() async throws {
        let store = InMemorySecretStore(person())
        let (app, engines) = world(store)
        await app.start()
        let player = try #require(app.player)
        await player.play("b1")
        server.refuseSignIn()
        await app.library?.load()
        await wait { app.signInNeeded }
        #expect(app.signInNeeded && app.isAskingToSignIn)
        #expect(app.player === player && engines().first?.isPlaying == true)
        #expect(try store.load() == person())
        #expect(app.signIn.address == "books.example.com" && app.signIn.username == "demo")

        server.accept("access-9")
        await app.finishSignIn(person(access: "access-9"))
        #expect(!app.signInNeeded && !app.isAskingToSignIn)
        #expect(app.player === player && engines().count == 1 && engines()[0].isPlaying)
        engines()[0].reach(5060)
        await player.pause()
        #expect(server.savedPlace == 5060)
        #expect(app.library?.error == nil)
    }

    @Test func comingToTheFrontTriesARefusedSignInAgain() async {
        let (app, _) = world(InMemorySecretStore(person()))
        await app.start()
        server.refuseSignIn()
        await app.library?.load()
        await wait { app.signInNeeded }
        app.isAskingToSignIn = false
        let before = server.count("/auth/refresh")
        await app.cameToFront()
        #expect(server.count("/auth/refresh") > before)
        #expect(app.signInNeeded)
        // Asked once; someone who said Not Now isn't asked every time.
        #expect(!app.isAskingToSignIn)
    }

    @Test func comingToTheFrontLoadsALibraryThatCouldNotLoad() async throws {
        server.failLibrary()
        let (app, _) = world(InMemorySecretStore(person()))
        await app.start()
        let library = try #require(app.library)
        await library.load()
        #expect(library.couldNotLoad)
        server.failLibrary(false)
        await app.cameToFront()
        #expect(library.error == nil && library.books.count == 1)
    }

    /// Listening was sent again, and the library still said "Can't reach the server". The signal may
    /// be gone too briefly for the listening to notice.
    @Test(arguments: [true, false]) func theLibraryLoadsOnceListeningGetsThroughAgain(briefly: Bool) async throws {
        let (app, _) = world(InMemorySecretStore(person()))
        await app.start()
        let library = try #require(app.library), player = try #require(app.player)
        await player.play("b1")
        server.loseSignal()
        await library.load()
        if !briefly { await player.pause() }
        #expect(library.error == .offline && player.isPlaceOnDeviceOnly == !briefly)
        try await Task.sleep(for: .seconds(1.5))
        server.loseSignal(false)
        await player.resume()
        try await Task.sleep(for: .seconds(1.5))
        await player.pause()
        await wait { library.error == nil }
        #expect(library.error == nil && library.books.count == 1)
        await player.stop()
    }

    @Test func signingInAsSomeoneElseStartsAfresh() async throws {
        let (app, engines) = world(InMemorySecretStore(person()))
        await app.start()
        let first = try #require(app.player)
        await first.play("b1")
        server.accept("access-2")
        await app.finishSignIn(person("u2", access: "access-2"))
        #expect(app.player !== first && engines().count == 2)
        #expect(!engines()[0].isPlaying)
        #expect(app.credentials?.userID == "u2")
    }

    @Test func signingOutNeverWaitsOnASlowServer() async throws {
        let store = InMemorySecretStore(person())
        let (app, engines) = world(store)
        await app.start()
        await app.player?.play("b1")
        server.hang()
        let began = ContinuousClock.now
        async let out: Void = app.signOut()
        await wait(1) { (try? store.load()) == nil }
        #expect(try store.load() == nil)
        await out
        #expect(ContinuousClock.now - began < .seconds(5))
        #expect(app.library == nil && app.credentials == nil && engines().first?.isPlaying == false)
        await wait(2) { server.count("/logout") == 1 }
        #expect(server.count("/logout") == 1)
    }

    @Test func signingOutRemovesTheHistory() async throws {
        let (app, _) = world(InMemorySecretStore(person()))
        await app.start()
        let player = try #require(app.player)
        await player.play("b1")
        player.seek(to: 20_000)
        let folder = app.downloadStore.historyFolder.path(percentEncoded: false)
        #expect(player.history?.lines.count == 1 && FileManager.default.fileExists(atPath: folder))
        await app.signOut()
        #expect(!FileManager.default.fileExists(atPath: folder) && app.finish == nil)
    }

    @Test func aKeychainThatRefusesSaysSo() async {
        let (app, _) = world(PickyStore())
        await app.start()
        await app.finishSignIn(person())
        #expect(app.signIn.state == .failed("Couldn't save your sign-in on this device."))
        #expect(app.library == nil)
    }

    @Test func aLockedPhoneIsNotSignedOut() async {
        let store = LockedStore()
        let (app, _) = world(store)
        let car = CarPlaySceneDelegate()
        car.app = app
        await car.fillLists()
        #expect(app.isLocked && app.isStarting && app.library == nil)
        #expect(car.libraryTab.emptyViewTitleVariants == ["Unlock Your iPhone"])
        store.unlock()
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await wait { !car.libraryTab.sections.isEmpty }
        #expect(app.library != nil && !app.isLocked && !app.isStarting)
        #expect(car.libraryTab.sections.first?.items.count == 1)
    }

    @Test func theCarLoadsTheLibraryWithNoWindow() async {
        let (app, _) = world(InMemorySecretStore(person()))
        let car = CarPlaySceneDelegate()
        car.app = app
        await car.fillLists()
        #expect(app.library?.books.map(\.id) == ["b1"])
        #expect(car.libraryTab.sections.first?.items.count == 1)
        #expect(car.continueTab.sections.first?.items.count == 1)
    }

    @Test func theCarFetchesACoverOnce() async {
        CoverStore.shared.empty()
        let (app, _) = world(InMemorySecretStore(person()))
        let car = CarPlaySceneDelegate()
        car.app = app
        await car.fillLists()
        await wait(2) { server.count("/cover") > 0 }
        let asked = server.count("/cover")
        let library = server.count("/items")
        for _ in 0..<5 { await car.fillLists() }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(server.count("/cover") == asked && server.count("/items") == library)
    }

    @Test func theCarFollowsSigningIn() async {
        let (app, _) = world(InMemorySecretStore())
        let car = CarPlaySceneDelegate()
        car.app = app
        await car.fillLists()
        #expect(car.libraryTab.emptyViewTitleVariants == ["Sign In on iPhone"])
        await app.finishSignIn(person())
        await wait { !car.libraryTab.sections.isEmpty }
        #expect(car.libraryTab.sections.first?.items.count == 1)
        #expect(car.libraryTab.emptyViewTitleVariants != ["Sign In on iPhone"])
    }

    @Test func theCarShowsTheDownloadsWhenTheServerIsBroken() async throws {
        let (app, _) = world(InMemorySecretStore(person()))
        app.downloadStore.claim(for: "u1")
        let file = DownloadedBook.File(track: AudioTrack(index: 1, duration: 60), name: "track-1.mp3")
        try app.downloadStore.save(DownloadedBook(id: "b1", title: "Three Parts", author: "Ben Example", duration: 60, chapters: [],
                                                  files: [file], downloadedAt: Date()))
        try Data([0]).write(to: app.downloadStore.fileURL(for: "b1", name: file.name))
        server.failLibrary()
        let car = CarPlaySceneDelegate()
        car.app = app
        await car.fillLists()
        #expect(car.continueTab.emptyViewTitleVariants == ["Can't Load Books"])
        #expect(car.continueTab.emptyViewSubtitleVariants == ["Only downloaded books play now."])
        #expect(car.libraryTab.sections.first?.items.count == 1 && car.libraryTab.sections.first?.header == "Downloads")
    }
}

@MainActor
struct CoverStoreTests {
    @Test func signingOutForgetsTheCovers() async throws {
        let server = SmallServer()
        let client = ABSClient(server: person().server, keeper: TokenKeeper(store: InMemorySecretStore(person()), transport: server),
                               transport: server)
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold covers \(UUID().uuidString)")
        let saved = DownloadStore(root: folder)
        try FileManager.default.createDirectory(at: saved.folder(for: "b1"), withIntermediateDirectories: true)
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        try picture.write(to: saved.coverURL(for: "b1"))
        let covers = CoverStore()
        #expect(await covers.image(for: "b1", pixels: 100, client: client, saved: saved) != nil)
        try FileManager.default.removeItem(at: folder)
        #expect(await covers.image(for: "b1", pixels: 100, client: client, saved: saved) != nil)
        covers.empty()
        #expect(await covers.image(for: "b1", pixels: 100, client: client, saved: saved) == nil)
    }
}
