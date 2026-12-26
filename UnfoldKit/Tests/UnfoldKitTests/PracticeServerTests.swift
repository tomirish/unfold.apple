import Foundation
import Testing
@testable import UnfoldKit

/// A real Audiobookshelf to practise on. It runs only when `UNFOLD_SERVER`, `UNFOLD_LISTENER_PASSWORD`,
/// `UNFOLD_NODOWNLOAD_PASSWORD` and `UNFOLD_ADMIN_PASSWORD` are in the environment, and only on a
/// server that holds the seven made-up books and nothing else: these tests write places, marks and
/// playlists.
enum Practice {
    static let environment = ProcessInfo.processInfo.environment
    static var isThere: Bool { ["SERVER", "LISTENER_PASSWORD", "NODOWNLOAD_PASSWORD", "ADMIN_PASSWORD"].allSatisfy { environment["UNFOLD_\($0)"] != nil } }
    static var server: ServerAddress { get throws { try ServerAddress(parsing: environment["UNFOLD_SERVER"] ?? "") } }
    static let books: Set<String> = ["Bare Walls", "Gap in the Middle", "The Lantern Keeper", "The Long Night Almanac", "Three Rivers", "Twelve Chapters"]

    struct NotThePracticeServer: Error {}

    static func signIn(_ account: String) async throws -> Credentials {
        try await ABSClient.signIn(to: try server, username: account, password: environment["UNFOLD_\(account.uppercased())_PASSWORD"] ?? "",
                                   transport: URLSessionTransport())
    }
}

/// The way to the server, which a test can cut.
private final class Wire: HTTPTransport, @unchecked Sendable {
    private let real = URLSessionTransport()
    private let lock = NSLock()
    private var cut = false
    private var log: [String] = []
    var isCut: Bool {
        get { lock.withLock { cut } }
        set { lock.withLock { cut = newValue } }
    }
    var sent: [String] { lock.withLock { log } }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        if isCut { throw URLError(.notConnectedToInternet) }
        lock.withLock { log.append("\(request.httpMethod ?? "") \(request.path)") }
        return try await real.send(request)
    }
}

/// One device with all of Unfold but its sound and its screens, on the practice server.
@MainActor
private final class RealPhone {
    let wire = Wire()
    let store = tempStore()
    let engine = FakeAudioEngine()
    let keeper: TokenKeeper
    let secrets: InMemorySecretStore
    let client: ABSClient
    let offline: OfflinePlayback
    let player: Player
    let library: LibraryModel
    let upNext: UpNextModel
    let ahead: AheadDownloads
    let browse: BrowseModel
    let finish: FinishModel
    let downloads: DownloadsModel
    let sleep: SleepSettings
    let settings: PlaybackSettings
    /// Book ids by title.
    private(set) var ids: [String: String] = [:]
    /// Seconds the device's own time has been moved on, for listening and for waiting.
    final class Time: @unchecked Sendable { var played = 1000.0, away = 0.0 }
    let time = Time()

    init(_ account: String = "listener", name: String = "practice-phone") async throws {
        let credentials = try await Practice.signIn(account)
        secrets = InMemorySecretStore(credentials)
        keeper = TokenKeeper(store: secrets, transport: wire)
        client = ABSClient(server: credentials.server, keeper: keeper, transport: wire, userID: credentials.userID)
        store.claim(for: credentials.userID)
        let time = time, store = store, owner = credentials.userID
        let now: @Sendable () -> Date = { Date().addingTimeInterval(time.away) }
        offline = OfflinePlayback(remote: client, local: client, store: store, patience: .seconds(10), now: now)
        let defaults = UserDefaults(suiteName: "unfold-practice-\(UUID().uuidString)")!
        sleep = SleepSettings(defaults: defaults)
        settings = PlaybackSettings(defaults: defaults)
        settings.rewinds = false
        player = Player(api: offline, engine: engine, device: DeviceInfo(deviceId: name, clientVersion: "0.1.0", model: "Practice"),
                        speeds: BookSpeeds(defaults: defaults), boosts: BookBoosts(defaults: defaults), settings: settings,
                        sleepSettings: sleep,
                        uptime: { time.played }, now: now)
        library = LibraryModel(api: client, defaults: defaults)
        library.onProgress = { store.noteServerPlaces($0, for: owner) }
        library.placeHere = { store.place(of: $0) }
        upNext = UpNextModel(api: client, library: library, store: store, defaults: defaults)
        downloads = DownloadsModel(store: store, fetcher: FakeFileFetcher())
        ahead = AheadDownloads(upNext: upNext, library: library, downloads: downloads, store: store, client: client, defaults: defaults)
        player.playOn(with: upNext, downloads: ahead, library: library)
        browse = BrowseModel(library: library, api: client, defaults: defaults)
        finish = FinishModel(player: player, playback: offline)
        await library.load()
        ids = Dictionary(uniqueKeysWithValues: library.books.map { ($0.title, $0.id) })
        guard ids.count == 7, Practice.books.isSubset(of: ids.keys) else { throw Practice.NotThePracticeServer() }
        await upNext.refresh()
    }

    func id(_ title: String) throws -> String { try #require(ids[title]) }

    func hear(_ seconds: Int) async {
        for _ in 0..<seconds {
            time.played += 1
            let ended = engine.advance(1, lengths: player.session?.audioTracks.map(\.duration) ?? [])
            await player.tick()
            if let ended { await player.handle(.trackEnded(ended)) }
        }
    }

    /// What the server itself says of a book, in an answer of its own.
    func truth(_ title: String) async throws -> MediaProgress? { try await client.progress()[id(title)] }

    /// Puts a book somewhere by the web app's own call, as the start of a test.
    func put(_ title: String, at place: Double) async throws {
        let id = try id(title)
        _ = try await client.send("PATCH", "api/me/progress/\(id)", body: ["isFinished": false])
        _ = try await client.send("PATCH", "api/me/progress/\(id)", body: ["currentTime": place + 1])
        _ = try await client.send("PATCH", "api/me/progress/\(id)", body: ["currentTime": place])
        await library.load()
    }

    var playing: String? { player.session?.libraryItemId }
    /// Unfold's own playlist as the server has it, by title. Nil when there is none.
    func listThere() async throws -> [String]? {
        let library = try #require(library.current?.id)
        return try await client.playlists(in: library).first(where: \.isUpNext)?.bookIDs.compactMap { id in ids.first { $0.value == id }?.key }
    }
    func clearList() async throws {
        let library = try #require(library.current?.id)
        for list in try await client.playlists(in: library) { try await client.deletePlaylist(list.id) }
        await upNext.refresh()
    }
}

@MainActor
@Suite(.serialized, .enabled(if: Practice.isThere, "no practice server in the environment"))
struct PracticeServerTests {
    @Test func upNextIsAPlaylistThatGoesWithItsLastBook() async throws {
        let phone = try await RealPhone()
        try await phone.clearList()
        let rivers = try phone.id("Three Rivers"), walls = try phone.id("Bare Walls"), keeper = try phone.id("The Lantern Keeper")
        await phone.upNext.add([rivers])
        await phone.upNext.add([walls, keeper])
        #expect(phone.upNext.problem == nil)
        #expect(try await phone.listThere() == ["Three Rivers", "Bare Walls", "The Lantern Keeper"])
        await phone.upNext.move(from: [2], to: 0)
        #expect(try await phone.listThere() == ["The Lantern Keeper", "Three Rivers", "Bare Walls"])
        #expect(phone.upNext.picked.map(\.title) == ["The Lantern Keeper", "Three Rivers", "Bare Walls"])
        // Another device sees the same.
        let tablet = try await RealPhone(name: "practice-tablet")
        #expect(tablet.upNext.picked.map(\.title) == ["The Lantern Keeper", "Three Rivers", "Bare Walls"])
        await phone.upNext.remove([rivers])
        #expect(try await phone.listThere() == ["The Lantern Keeper", "Bare Walls"])
        await phone.upNext.remove([walls, keeper])
        #expect(try await phone.listThere() == nil)
        #expect(phone.upNext.picked.isEmpty && phone.upNext.problem == nil)
        // The other device still knows the list that went, and adds to it.
        await tablet.upNext.add([try phone.id("Twelve Chapters")])
        #expect(tablet.upNext.problem == nil && tablet.upNext.picked.map(\.title) == ["Twelve Chapters"])
        #expect(try await phone.listThere() == ["Twelve Chapters"])
        await phone.upNext.refresh()
        #expect(phone.upNext.picked.map(\.title) == ["Twelve Chapters"])
        try await phone.clearList()
    }

    @Test func atTheEndOfABookTheNextOnePlays() async throws {
        let phone = try await RealPhone()
        try await phone.clearList()
        try await phone.put("Bare Walls", at: 20)
        try await phone.put("The Lantern Keeper", at: 30)
        await phone.upNext.add([try phone.id("The Lantern Keeper")])
        await phone.player.play(try phone.id("Bare Walls"))
        #expect(phone.player.elapsed == 20)
        phone.player.seek(to: 117)
        await phone.hear(4)
        #expect(phone.playing == (try phone.id("The Lantern Keeper")) && phone.player.isPlaying && phone.player.elapsed >= 30)
        #expect(try await phone.truth("Bare Walls")?.isFinished == true)
        await phone.hear(16)
        await phone.player.stop()
        #expect(try await phone.truth("The Lantern Keeper")?.currentTime == phone.player.elapsed)
        await phone.upNext.refresh()
        #expect(try await phone.listThere() == nil)
        // To sleep at the end of a chapter: nothing follows.
        try await phone.put("Bare Walls", at: 20)
        await phone.upNext.add([try phone.id("The Lantern Keeper")])
        await phone.player.play(try phone.id("Bare Walls"))
        phone.player.sleepAtEndOfChapter()
        phone.player.seek(to: 117)
        await phone.hear(4)
        #expect(phone.playing == nil && phone.player.sleep == .off)
        try await phone.clearList()
    }

    @Test(arguments: [false, true]) func finishedAndUndoneThePlaceIsBackExactly(isCutBetween: Bool) async throws {
        let phone = try await RealPhone()
        try await phone.put("Twelve Chapters", at: 123.456)
        await phone.player.play(try phone.id("Twelve Chapters"))
        #expect(phone.player.elapsed == 123.456)
        await phone.hear(20)
        await phone.finish.markFinished()
        let place = try #require(phone.finish.marked?.place)
        await phone.finish.settled()
        var there = try #require(try await phone.truth("Twelve Chapters"))
        #expect(there.isFinished && there.currentTime == place && abs(place - 143.456) < 0.001)
        phone.wire.isCut = isCutBetween
        await phone.finish.undo()
        await phone.finish.settled()
        if isCutBetween {
            phone.wire.isCut = false
            await phone.offline.sendPending()
        }
        there = try #require(try await phone.truth("Twelve Chapters"))
        #expect(!there.isFinished && there.currentTime == place)
        #expect(phone.store.listening.records().isEmpty)
        await phone.library.load()
        #expect(phone.library.continueListening.contains { $0.title == "Twelve Chapters" })
    }

    /// A book never begun has no row on the server. Marking it makes one.
    @Test func aBookNeverHeardIsMarkedAndUndone() async throws {
        let phone = try await RealPhone()
        await phone.player.play(try phone.id("Three Rivers"))
        phone.player.seek(to: 0)
        await phone.finish.markFinished()
        await phone.finish.settled()
        #expect(try await phone.truth("Three Rivers")?.isFinished == true)
        await phone.finish.undo()
        await phone.finish.settled()
        let there = try await phone.truth("Three Rivers")
        #expect(there?.isFinished != true && there?.currentTime ?? 0 == 0)
        #expect(phone.store.listening.records().isEmpty)
    }

    private func total(_ phone: RealPhone) async throws -> Double? { try await phone.client.listeningStats().totalTime }

    /// From a book's page, with nothing playing: the marks alone, and no listening.
    @Test func aBookThatIsNotPlayingIsMarkedAndUndone() async throws {
        let phone = try await RealPhone()
        let heard = try await total(phone)
        let id = try phone.id("The Long Night Almanac"), book = MarkedBook(id: id, title: "The Long Night Almanac", author: "", duration: 144_000)
        // Half way.
        try await phone.put("The Long Night Almanac", at: 5000.25)
        await phone.finish.markFinished(book)
        await phone.finish.settled()
        #expect(try await phone.truth("The Long Night Almanac")?.isFinished == true)
        await phone.library.load()
        #expect(phone.library.finished.contains(id) && !phone.library.continueListening.contains { $0.id == id })
        await phone.finish.undo()
        await phone.finish.settled()
        var there = try #require(try await phone.truth("The Long Night Almanac"))
        #expect(!there.isFinished && there.currentTime == 5000.25)
        await phone.library.load()
        #expect(phone.library.continueListening.contains { $0.id == id })
        // With no connection, and sent later.
        phone.wire.isCut = true
        await phone.finish.markFinished(book)
        await phone.finish.settled()
        #expect(phone.library.finished.contains(id))
        phone.wire.isCut = false
        await phone.offline.sendPending()
        there = try #require(try await phone.truth("The Long Night Almanac"))
        #expect(there.isFinished && there.currentTime == 5000.25)
        // Not finished, which is the beginning, and that undone: finished on the day it was.
        let date = try #require(there.finishedAt)
        await phone.library.load()
        try await Task.sleep(for: .seconds(1))
        await phone.finish.markNotFinished(book)
        await phone.finish.settled()
        there = try #require(try await phone.truth("The Long Night Almanac"))
        #expect(!there.isFinished && there.currentTime == 0)
        await phone.finish.undo()
        await phone.finish.settled()
        there = try #require(try await phone.truth("The Long Night Almanac"))
        #expect(there.isFinished && there.finishedAt == date)
        #expect(phone.store.listening.records().isEmpty && phone.playing == nil)
        #expect(!phone.wire.sent.contains { $0.hasSuffix("/play") || $0.hasSuffix("/sync") })
        #expect(try await total(phone) == heard)
    }

    /// A book the server has no row for: marking makes one, and undoing leaves it not started.
    @Test func aBookNeverBegunIsMarkedFromItsPageAndUndone() async throws {
        let phone = try await RealPhone()
        let id = try phone.id("Bare Walls")
        struct Row: Decodable { let id: String, libraryItemId: String }
        struct Me: Decodable { let mediaProgress: [Row] }
        for row in try JSONDecoder().decode(Me.self, from: try await phone.client.get("api/me")).mediaProgress where row.libraryItemId == id {
            _ = try await phone.client.send("DELETE", "api/me/progress/\(row.id)")
        }
        await phone.library.load()
        #expect(try await phone.truth("Bare Walls") == nil)
        await phone.finish.markFinished(MarkedBook(id: id, title: "Bare Walls", author: "", duration: 120))
        await phone.finish.settled()
        #expect(try await phone.truth("Bare Walls")?.isFinished == true)
        await phone.finish.undo()
        await phone.finish.settled()
        let there = try #require(try await phone.truth("Bare Walls"))
        #expect(!there.isFinished && there.currentTime == 0)
        await phone.library.load()
        #expect(!phone.library.continueListening.contains { $0.id == id } && phone.library.progress[id]?.isBegun != true)
        #expect(!phone.wire.sent.contains { $0.contains("/session") || $0.hasSuffix("/play") })
        #expect(phone.store.listening.records().isEmpty)
    }

    @Test func removedFromContinueListeningAndBackWhenPlayed() async throws {
        let phone = try await RealPhone()
        try await phone.put("Twelve Chapters", at: 200)
        let id = try phone.id("Twelve Chapters")
        #expect(phone.library.continueListening.contains { $0.id == id })
        await phone.player.play(id)
        await phone.hear(5)
        #expect(await phone.library.removeFromContinueListening(id, player: phone.player, client: phone.client) == nil)
        #expect(try await phone.truth("Twelve Chapters")?.currentTime == 205)
        #expect(!phone.library.continueListening.contains { $0.id == id })
        // Asked anew, and by a device that was not there.
        await phone.library.load()
        #expect(!phone.library.continueListening.contains { $0.id == id })
        let tablet = try await RealPhone(name: "practice-tablet")
        #expect(!tablet.library.continueListening.contains { $0.id == id })
        await tablet.player.play(id)
        await tablet.hear(16)
        await tablet.player.stop()
        await phone.library.load()
        #expect(phone.library.continueListening.first?.id == id)
    }

    @Test func theTruePlaceIsKeptThroughSleepAndTheRewind() async throws {
        let phone = try await RealPhone()
        phone.settings.rewinds = true
        try await phone.put("The Long Night Almanac", at: 100_000)
        await phone.player.play(try phone.id("The Long Night Almanac"))
        phone.player.setSleep(.remaining(20))
        await phone.hear(20)
        await phone.player.settled()
        #expect(!phone.player.isPlaying)
        #expect(try await phone.truth("The Long Night Almanac")?.currentTime == 100_020)
        phone.time.away = 8 * 3600
        await phone.player.resume()
        #expect(phone.player.elapsed == 99_990 && phone.player.movedFrom == nil)
        phone.time.away = 0
        await phone.hear(15)
        await phone.player.stop()
        #expect(try await phone.truth("The Long Night Almanac")?.currentTime == 100_005)
    }

    /// Whoever listened last keeps their place, also when that comes to the server later.
    @Test(arguments: [true, false]) func aPhoneWithNoConnectionAndATablet(phoneWasLast: Bool) async throws {
        let phone = try await RealPhone(), tablet = try await RealPhone(name: "practice-tablet")
        try await phone.put("The Long Night Almanac", at: 5000)
        let id = try phone.id("The Long Night Almanac")
        for device in [phone, tablet] {
            await device.player.play(id)
            await device.hear(16)
            await device.player.pause()
        }
        // Ten minutes heard on each, the phone's with no connection.
        let start = tablet.player.elapsed
        phone.wire.isCut = true
        phone.time.away = phoneWasLast ? 0 : -1200
        await phone.player.resume()
        await phone.hear(600)
        await phone.player.stop()
        phone.time.away = 0
        tablet.time.away = phoneWasLast ? -600 : 0
        await tablet.player.resume()
        await tablet.hear(700)
        await tablet.player.stop()
        let onTablet = tablet.player.elapsed, onPhone = phone.player.elapsed
        #expect(onTablet == start + 700)
        phone.wire.isCut = false
        await phone.offline.sendPending()
        let there = try await phone.truth("The Long Night Almanac")?.currentTime
        #expect(there == (phoneWasLast ? onPhone : onTablet), "phone \(onPhone), tablet \(onTablet)")
        #expect(phone.store.listening.records().isEmpty)
    }

    @Test func aBookInThreeFilesPlaysFromEach() async throws {
        let phone = try await RealPhone()
        try await phone.put("Three Rivers", at: 110)
        await phone.player.play(try phone.id("Three Rivers"))
        #expect(phone.engine.loaded.count == 3 && phone.player.chapters.count == 3)
        for url in phone.engine.loaded {
            // As the audio player asks: no token, and a part of the file.
            var request = URLRequest(url: url)
            request.setValue("bytes=0-99", forHTTPHeaderField: "Range")
            let answer = try await phone.wire.send(request)
            #expect(answer.status == 206 && answer.body.count == 100)
        }
        await phone.hear(20)
        #expect(phone.engine.place.track == 1)
        await phone.player.pause()
        let place = try #require(try await phone.truth("Three Rivers")?.currentTime)
        #expect(abs(place - 130) < 0.1 && place == phone.player.elapsed)
        await phone.player.stop()
    }

    /// The second of its three files is gone from the server's disk.
    @Test func aFileThatIsGoneStopsTheBookAndThePlaceStays() async throws {
        let phone = try await RealPhone()
        try await phone.put("Gap in the Middle", at: 100)
        await phone.player.play(try phone.id("Gap in the Middle"))
        #expect(phone.engine.loaded.count == 3)
        #expect(try await phone.wire.send(URLRequest(url: phone.engine.loaded[1])).status == 404)
        await phone.hear(20)
        phone.player.seek(to: 119)
        await phone.hear(2)
        let place = phone.player.elapsed
        // As AVFoundation tells it, before and after the new session.
        await phone.player.handle(.failed(1))
        await phone.player.handle(.failed(1))
        await phone.player.settled()
        #expect(!phone.player.isPlaying && phone.player.failure != nil && phone.player.elapsed == place)
        await phone.player.stop()
        #expect(try await phone.truth("Gap in the Middle")?.currentTime == place)
    }

    @Test func anAccountThatMayNotDownloadIsToldSo() async throws {
        let phone = try await RealPhone("nodownload")
        #expect(try await phone.client.mayDownload() == false)
        try await phone.put("The Long Night Almanac", at: 9000)
        await phone.player.play(try phone.id("The Long Night Almanac"))
        await phone.hear(15)
        phone.ahead.check()
        await phone.ahead.settled()
        #expect(phone.ahead.isNotAllowed && phone.ahead.waitingReason?.contains("doesn't let this account download") == true)
        let book = try await phone.client.book(try phone.id("Bare Walls"))
        let job = try #require(phone.client.downloadJobs(for: book).first)
        var request = URLRequest(url: job.url)
        request.setValue("Bearer \(try await phone.client.currentToken())", forHTTPHeaderField: "Authorization")
        #expect(DownloadProblem(status: try await phone.wire.send(request).status, token: nil) == .server(403))
        await phone.player.stop()
    }

    @Test func listsAndCollectionsAndPlayingOnFromOne() async throws {
        let phone = try await RealPhone()
        try await phone.clearList()
        let library = try #require(phone.library.current?.id)
        let titles = ["Three Rivers", "Bare Walls", "Twelve Chapters"], ids = try titles.map(phone.id)
        struct New: Encodable {
            struct Item: Encodable { let libraryItemId: String }
            let name: String, libraryId: String, items: [Item], description = ""
        }
        struct NewCollection: Encodable { let name: String, libraryId: String, books: [String] }
        _ = try await phone.client.post("api/playlists", json: New(name: "Winter", libraryId: library, items: ids.map(New.Item.init)))
        let admin = try await Practice.signIn("admin")
        let adminClient = ABSClient(server: admin.server, keeper: TokenKeeper(store: InMemorySecretStore(admin), transport: URLSessionTransport()),
                                    transport: URLSessionTransport())
        struct Made: Decodable { let id: String }
        let made = try JSONDecoder().decode(Made.self, from: try await adminClient.post("api/collections",
                                                                                         json: NewCollection(name: "Rivers and Walls", libraryId: library, books: Array(ids.prefix(2)))))
        await phone.browse.loadLists()
        await phone.browse.settled()
        #expect(phone.browse.listsError == nil)
        #expect(phone.browse.lists?.map(\.name) == ["Winter", "Rivers and Walls"])
        #expect(phone.browse.lists?.map { $0.books.map(\.title) } == [titles, Array(titles.prefix(2))])
        // Played from the first of the list, the rest come next, and the list itself is not touched.
        await phone.player.play(ids[0])
        await phone.upNext.goOn(through: ids, after: ids[0])
        #expect(try await phone.listThere() == ["Bare Walls", "Twelve Chapters"])
        await phone.browse.loadLists()
        #expect(phone.browse.lists?.map(\.name) == ["Winter", "Rivers and Walls"])
        await phone.player.stop()
        _ = try await adminClient.send("DELETE", "api/collections/\(made.id)")
        try await phone.clearList()
    }

    @Test func theTokensAreRenewedAndSigningOutEndsThem() async throws {
        let phone = try await RealPhone()
        let first = try await phone.client.currentToken()
        let second = try await phone.keeper.refresh(after: first, for: nil)
        #expect(second != first)
        #expect(try await phone.client.libraries().count == 1)
        let last = try #require(try phone.secrets.load())
        await phone.player.stop()
        await phone.keeper.signOut()
        #expect(try phone.secrets.load() == nil)
        // What was signed out can't be renewed any more.
        let again = TokenKeeper(store: InMemorySecretStore(last), transport: URLSessionTransport(), retryAfter: .zero)
        await #expect(throws: ABSError.self) { _ = try await again.refresh(after: last.accessToken, for: nil) }
    }
}
