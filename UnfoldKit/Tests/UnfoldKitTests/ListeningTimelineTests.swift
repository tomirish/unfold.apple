import Foundation
import Testing
@testable import UnfoldKit

/// The time in a test: it moves only when the test says so.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: Double = 1_000_000

    var seconds: Double { lock.withLock { time } }
    var date: Date { Date(timeIntervalSince1970: seconds) }
    var milliseconds: Double { seconds * 1000 }
    func advance(_ seconds: Double) { lock.withLock { time += seconds } }
}

/// Audiobookshelf's listening rules, as read in its source for 2.39.0 and 3.0.0.
final class FakeServer: @unchecked Sendable {
    struct Row {
        var time: Double
        var updatedAt: Double
        var isFinished = false
        var isHidden = false
        var finishedAt: Double?
    }

    /// The calls that can be slow, one by one.
    enum Route: CaseIterable { case play, sync, close, local, place, mark }

    enum Answer {
        case normally, never
        /// Opened at once, and answered a little later.
        case late
        /// Opened at once, and answered when `letGo` says so.
        case held
        case error(ABSError)
    }

    private struct Open {
        let user: String, device: String, book: String
        var heard: Double = 0
    }

    private let lock = NSRecursiveLock()
    private let clock: TestClock
    private var rows: [String: Row] = [:]
    private var open: [String: Open] = [:]
    private var closed: [Double] = []
    private var localHeard: [String: Double] = [:]
    private var tracks: [String: [AudioTrack]] = [:]
    private var plays: [String] = []
    private var synced: [String] = []
    private var reachable = true
    private var answers: [String: Answer] = [:]
    private var slowRoutes: Set<Route> = []
    private var ahead: Double = 0
    private var refusals: [String: Int] = [:]
    private var refused: [String] = []

    init(_ clock: TestClock, lag: Duration = .milliseconds(600)) {
        self.clock = clock
        self.lag = lag
    }

    /// How far the server's own clock is ahead of the devices', in seconds.
    var clockAhead: Double {
        get { lock.withLock { ahead } }
        set { lock.withLock { ahead = newValue } }
    }
    private var stamp: Double { clock.milliseconds + ahead * 1000 }
    /// These routes answer later than anyone waits. What was asked still happens.
    var slow: Set<Route> {
        get { lock.withLock { slowRoutes } }
        set { lock.withLock { slowRoutes = newValue } }
    }
    /// What was asked on these routes happens, and the answer gets lost on the way back.
    var answersLost: Set<Route> {
        get { lock.withLock { lostRoutes } }
        set { lock.withLock { lostRoutes = newValue } }
    }
    private var lostRoutes: Set<Route> = []
    fileprivate func loseAnswer(_ route: Route) throws { if answersLost.contains(route) { throw ABSError.offline } }

    let lag: Duration
    fileprivate func lag(_ route: Route) async {
        if route == .place {
            lock.withLock { placesAsked += 1 }
            var isHeldUp = false
            while !lock.withLock({ mayTellPlace() }) {
                if !isHeldUp { StoryPatience.runOut() }
                isHeldUp = true
                await Task.detached { try? await Task.sleep(for: .milliseconds(2)) }.value
            }
        }
        guard slow.contains(route) else { return }
        StoryPatience.runOut()
        let lag = self.lag
        await Task.detached { try? await Task.sleep(for: lag) }.value
    }

    /// How many more questions for a place are answered; the rest wait. Nil for all of them.
    var placesToTell: Int? {
        get { lock.withLock { placesLeft } }
        set { lock.withLock { placesLeft = newValue } }
    }
    private var placesLeft: Int?
    private var placesAsked = 0
    var questions: Int { lock.withLock { placesAsked } }
    private func mayTellPlace() -> Bool {
        guard let left = placesLeft else { return true }
        placesLeft = max(0, left - 1)
        return left > 0
    }

    // MARK: What a test sets and sees

    func addBook(_ id: String, tracks lengths: [Double], type: String = "audio/mpeg") {
        lock.withLock { tracks[id] = lengths.enumerated().map { AudioTrack(index: $0 + 1, duration: $1, mimeType: type) } }
    }
    func tracks(of book: String) -> [AudioTrack] { lock.withLock { tracks[book] ?? [] } }
    func duration(of book: String) -> Double { tracks(of: book).reduce(0) { $0 + $1.duration } }

    /// Another app, or another device, puts someone's place somewhere.
    func set(_ time: Double, in book: String, for user: String = "u1", finished: Bool = false) {
        lock.withLock { rows["\(user)|\(book)"] = Row(time: time, updatedAt: stamp, isFinished: finished, finishedAt: finished ? stamp : nil) }
    }
    func row(_ book: String, for user: String = "u1") -> Row? { lock.withLock { rows["\(user)|\(book)"] } }
    func time(in book: String, for user: String = "u1") -> Double? { row(book, for: user)?.time }

    /// The answers held back go out.
    func letGo() { lock.withLock { isHolding = false } }
    private var isHolding = true
    fileprivate var holdsAnswers: Bool { lock.withLock { isHolding } }

    var signal: Bool {
        get { lock.withLock { reachable } }
        set { lock.withLock { reachable = newValue } }
    }
    /// The books that were deleted on the server.
    var gone: Set<String> {
        get { lock.withLock { deleted } }
        set { lock.withLock { deleted = newValue } }
    }
    private var deleted: Set<String> = []
    /// How `/play` answers for one book.
    func answerPlay(of book: String, _ answer: Answer) { lock.withLock { answers[book] = answer } }
    /// Whether a play of this book gets as far as being opened.
    func answers(_ book: String) -> Bool { if case .never = answer(for: book) { false } else { true } }
    /// How `/api/session/local` answers for one book: a deleted one is a 500, one out of reach a 403.
    func refuseLocal(_ book: String, with status: Int?) { lock.withLock { refusals[book] = status } }
    /// Every local session fails like this.
    func failLocal(with error: ABSError?) { lock.withLock { localError = error } }
    private var localError: ABSError?
    /// The books of the local sessions it would not take.
    var localsRefused: [String] { lock.withLock { refused } }
    /// How many local sessions it holds.
    var localsSent: Int { lock.withLock { localHeard.count } }
    var playsOpened: [String] { lock.withLock { plays } }
    var booksSynced: [String] { lock.withLock { synced } }
    var listened: Double {
        lock.withLock { closed.reduce(0, +) + open.values.reduce(0) { $0 + $1.heard } + localHeard.values.reduce(0, +) }
    }
    /// Open sessions live in memory only.
    func restart() {
        lock.withLock {
            closed += open.values.map(\.heard)
            open = [:]
        }
    }

    // MARK: The routes

    fileprivate func play(_ book: String, user: String, device: DeviceInfo) throws -> PlaybackSession {
        try lock.withLock {
            try check()
            for (id, session) in open where session.device == device.deviceId {
                closed.append(session.heard)
                open[id] = nil
            }
            plays.append(book)
            let id = "session-\(plays.count)"
            open[id] = Open(user: user, device: device.deviceId, book: book)
            let row = rows["\(user)|\(book)"]
            return PlaybackSession(id: id, libraryItemId: book, displayTitle: "Three Parts", displayAuthor: "Ben Example",
                                   currentTime: row?.isFinished == true ? 0 : row?.time ?? 0,
                                   duration: duration(of: book), audioTracks: tracks[book] ?? [])
        }
    }

    fileprivate func answer(for book: String) -> Answer { lock.withLock { answers[book] ?? .normally } }

    fileprivate func sync(_ id: String, _ time: Double, _ heard: Double) throws {
        try lock.withLock {
            try check()
            guard let session = open[id] else { throw ABSError.server(404) }
            open[id]?.heard += heard
            synced.append(session.book)
            put(time, session.book, session.user, stamp: stamp)
        }
    }

    fileprivate func close(_ id: String, _ place: (time: Double, heard: Double)?) throws {
        if let place { try sync(id, place.time, place.heard) }
        try lock.withLock {
            try check()
            guard let session = open.removeValue(forKey: id) else { throw ABSError.server(404) }
            closed.append(session.heard)
        }
    }

    fileprivate func local(_ session: LocalSession, user: String) throws {
        try lock.withLock {
            try check()
            if let localError { throw localError }
            if let status = refusals[session.libraryItemId] {
                refused.append(session.libraryItemId)
                throw ABSError.server(status)
            }
            localHeard[session.id] = session.timeListening
            if let row = rows["\(user)|\(session.libraryItemId)"], row.updatedAt > session.updatedAt { return }
            put(session.currentTime, session.libraryItemId, user, stamp: session.updatedAt)
        }
    }

    fileprivate func progress(_ book: String, _ user: String) throws -> MediaProgress? {
        try lock.withLock {
            try check()
            if deleted.contains(book) { throw ABSError.server(404) }
            return rows["\(user)|\(book)"].map {
                MediaProgress(libraryItemId: book, currentTime: $0.time, duration: duration(of: book), isFinished: $0.isFinished,
                              lastUpdate: $0.updatedAt, isHidden: $0.isHidden, finishedAt: $0.finishedAt)
            }
        }
    }

    fileprivate func finish(_ book: String, _ user: String, at date: Double?) throws {
        try lock.withLock {
            try check()
            var row = rows["\(user)|\(book)"] ?? Row(time: 0, updatedAt: stamp)
            row.finishedAt = date ?? (row.isFinished ? row.finishedAt : stamp)
            row.isFinished = true
            row.updatedAt = stamp
            rows["\(user)|\(book)"] = row
        }
    }

    /// As in Audiobookshelf 3.0.0: a book that is no longer finished starts at its beginning.
    fileprivate func unfinish(_ book: String, _ user: String) throws {
        try lock.withLock {
            try check()
            marksTakenOff += 1
            guard let row = rows["\(user)|\(book)"], row.isFinished else { return }
            rows["\(user)|\(book)"] = Row(time: 0, updatedAt: stamp)
        }
    }
    /// Off Continue Listening. The place stays.
    fileprivate func hide(_ book: String, _ user: String) throws {
        try lock.withLock {
            try check()
            rows["\(user)|\(book)"]?.isHidden = true
            rows["\(user)|\(book)"]?.updatedAt = stamp
        }
    }
    private var marksTakenOff = 0
    var unfinishes: Int { lock.withLock { marksTakenOff } }

    private func check() throws { if !reachable { throw ABSError.offline } }

    /// A first row is stamped now and never finished, whatever was sent.
    private func put(_ time: Double, _ book: String, _ user: String, stamp: Double) {
        guard var row = rows["\(user)|\(book)"] else {
            rows["\(user)|\(book)"] = Row(time: time, updatedAt: self.stamp)
            return
        }
        let isNearEnd = duration(of: book) - time <= 10
        if isNearEnd { row.isFinished = true } else if time != row.time { row.isFinished = false }
        if time != row.time { row.isHidden = false }
        row.time = time
        row.updatedAt = stamp
        rows["\(user)|\(book)"] = row
    }
}

/// One person's way to the fake server.
struct FakeConnection: PlaybackAPI, LocalSessionAPI, ContinueListeningAPI {
    let server: FakeServer
    let user: String

    func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession {
        await server.lag(.play)
        switch server.answer(for: bookID) {
        case .normally: return try server.play(bookID, user: user, device: device)
        case .error(let error): throw error
        case .late:
            let session = try server.play(bookID, user: user, device: device)
            try await Task.sleep(for: .milliseconds(150))
            return session
        case .held:
            let session = try server.play(bookID, user: user, device: device)
            while server.holdsAnswers { try await Task.sleep(for: .milliseconds(1)) }
            return session
        case .never:
            StoryPatience.runOut()
            try await Task.sleep(for: .seconds(3600))
            throw ABSError.offline
        }
    }
    func sync(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        await server.lag(.sync)
        try server.sync(session.id, currentTime, timeListened)
        try server.loseAnswer(.sync)
    }
    func close(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        await server.lag(.close)
        try server.close(session.id, (currentTime, timeListened))
    }
    func close(_ session: PlaybackSession) async throws { try server.close(session.id, nil) }
    func trackURL(session: PlaybackSession, track: AudioTrack) -> URL {
        URL(string: "https://books.example.com/public/session/\(session.id)/track/\(track.index)")!
    }
    func sendLocal(_ session: LocalSession) async throws {
        await server.lag(.local)
        try server.local(session, user: user)
        try server.loseAnswer(.local)
    }
    func place(of bookID: String) async throws -> MediaProgress? {
        await server.lag(.place)
        return try server.progress(bookID, user)
    }
    func markFinished(_ bookID: String, at date: Double?) async throws {
        await server.lag(.mark)
        try server.finish(bookID, user, at: date)
        try server.loseAnswer(.mark)
    }
    func hideFromContinueListening(_ bookID: String) async throws { try server.hide(bookID, user) }
    func markUnfinished(_ bookID: String) async throws {
        await server.lag(.mark)
        try server.unfinish(bookID, user)
        try server.loseAnswer(.mark)
    }
}

/// The library of the fake server: one book.
struct Shelf: LibraryAPI {
    let server: FakeServer
    private var book: BookSummary { BookSummary(id: "book", title: "Three Parts", author: "Ben Example", duration: 72000) }
    func libraries() async throws -> [Library] { [Library(id: "a", name: "Audiobooks", mediaType: "book")] }
    func allBooks(in libraryID: String, pageSize: Int) async throws -> [BookSummary] { [book] }
    func itemsInProgress() async throws -> [BookSummary] { [book] }
    func progress() async throws -> [String: MediaProgress] {
        try server.progress("book", "u1").map { ["book": $0] } ?? [:]
    }
}

/// One device with Unfold on it. Its disk outlives the app.
@MainActor
final class Phone {
    let server: FakeServer
    let clock: TestClock
    let store = tempStore()
    private(set) var engine: FakeAudioEngine
    private(set) var player: Player
    private(set) var playback: OfflinePlayback
    private var user: String
    private let device: DeviceInfo
    let settings: PlaybackSettings
    /// What Unfold keeps in the settings outlives it too.
    var sleep: SleepSettings { SleepSettings(defaults: defaults) }
    private let defaults = MemoryDefaults()

    init(_ server: FakeServer, _ clock: TestClock, user: String = "u1", name: String = "phone", rewinds: Bool = false) {
        settings = noRewind()
        settings.rewinds = rewinds
        self.server = server
        self.clock = clock
        self.user = user
        device = DeviceInfo(deviceId: name, clientVersion: "0.1.0", model: "iPhone")
        store.claim(for: user)
        (engine, playback, player) = Self.open(server, clock, store, user, device, settings, defaults)
    }

    private static func open(_ server: FakeServer, _ clock: TestClock, _ store: DownloadStore, _ user: String,
                             _ device: DeviceInfo, _ settings: PlaybackSettings,
                             _ defaults: UserDefaults) -> (FakeAudioEngine, OfflinePlayback, Player) {
        let api = FakeConnection(server: server, user: user)
        let engine = FakeAudioEngine()
        let playback = OfflinePlayback(remote: api, local: api, store: store, patience: StoryPatience(), now: { clock.date })
        let player = Player(api: playback, engine: engine, device: device,
                            speeds: BookSpeeds(defaults: defaults), boosts: BookBoosts(defaults: defaults), settings: settings,
                            sleepSettings: SleepSettings(defaults: defaults),
                            uptime: { clock.seconds }, now: { clock.date })
        return (engine, playback, player)
    }

    /// Unfold is closed by the system and opened again, or someone else signs in.
    func relaunch(as user: String? = nil) async {
        if let user {
            self.user = user
            store.claim(for: user)
        }
        (engine, playback, player) = Self.open(server, clock, store, self.user, device, settings, defaults)
        await playback.sendPending()
    }

    func download(_ book: String, noting place: Bool = true) throws {
        let files = server.tracks(of: book).map { DownloadedBook.File(track: $0, name: "track-\($0.index).mp3") }
        try store.save(DownloadedBook(id: book, title: "Three Parts", author: "Ben Example", duration: server.duration(of: book),
                                      chapters: [], files: files, downloadedAt: clock.date))
        for file in files { try Data("audio".utf8).write(to: store.fileURL(for: book, name: file.name)) }
    }

    /// The library loads, which brings everyone's places with it.
    func loadLibrary(_ books: String...) {
        var places: [String: MediaProgress] = [:]
        for book in books { places[book] = try? server.progress(book, user) }
        store.noteServerPlaces(places, for: user)
    }

    func comesToTheFront() async { await playback.sendPending() }

    /// Every call under way has got through or failed.
    func callsEnd() async {
        await player.settled()
        await playback.closed()
    }

    /// The same, with nobody waiting for what is being sent.
    func hearOn(_ seconds: Int) async {
        for _ in 0..<seconds {
            clock.advance(1)
            _ = engine.advance(1, lengths: player.session?.audioTracks.map(\.duration) ?? [])
            await player.tick()
        }
    }

    /// Time passes, a second at a time, with the audio playing when it can.
    func hear(_ seconds: Int) async {
        for _ in 0..<seconds {
            clock.advance(1)
            let ended = engine.advance(1, lengths: player.session?.audioTracks.map(\.duration) ?? [])
            await player.tick()
            await player.settled()
            if let ended { await player.handle(.trackEnded(ended)) }
        }
    }
}

/// What the server holds after an evening of listening, told step by step.
@MainActor
struct ListeningTimelineTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone

    init() {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        phone = Phone(server, clock)
    }

    /// L2: what was heard after the signal dropped used to be lost.
    @Test(arguments: [false, true]) func listeningAfterTheSignalDropsIsKept(killed: Bool) async throws {
        server.set(1000, in: "book")
        try phone.download("book")
        await phone.player.play("book")
        await phone.hear(15)
        #expect(server.time(in: "book") == 1015)
        server.signal = false
        await phone.hear(6000)
        #expect(phone.player.isPlaceOnDeviceOnly)
        if killed { await phone.relaunch() } else { await phone.player.stop() }
        clock.advance(600)
        server.signal = true
        await phone.player.play("book")
        #expect(phone.player.elapsed == 7015)
        #expect(server.time(in: "book") == 7015)
        #expect(server.listened == 6015)
    }

    /// L3: an offline play was sent once and then forgotten while it went on.
    @Test func anOfflinePlayGoesOnCountingAfterItIsSent() async throws {
        server.signal = false
        try phone.download("book")
        await phone.player.play("book")
        await phone.hear(60)
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 60)
        await phone.hear(6000)
        await phone.player.stop()
        #expect(server.time(in: "book") == 6060)
        #expect(server.listened == 6060)
    }

    @Test func comingToTheFrontOfflineKeepsAPlayThatJustBegan() async throws {
        server.signal = false
        try phone.download("book")
        await phone.player.play("book")
        await phone.hear(5)
        await phone.comesToTheFront()
        await phone.hear(6000)
        await phone.player.stop()
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 6005)
    }

    /// L4: an offline start ignored the place the server had, and then overwrote it.
    @Test func anOfflineStartUsesTheServersPlace() async throws {
        server.set(36000, in: "book")
        try phone.download("book")
        phone.loadLibrary("book")
        server.signal = false
        clock.advance(60)
        await phone.player.play("book")
        #expect(phone.player.elapsed == 36000)
        await phone.hear(30)
        await phone.player.stop()
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 36030)
    }

    /// L6: the first place a book gets is stamped as it arrives, and later ones then looked too old.
    @Test func severalOfflinePlaysOfANewBookEndAtTheLast() async throws {
        server.signal = false
        try phone.download("book")
        await phone.player.play("book")
        await phone.hear(1200)
        await phone.player.stop()
        clock.advance(86400)
        await phone.player.play("book")
        #expect(phone.player.elapsed == 1200)
        await phone.hear(1800)
        await phone.player.stop()
        clock.advance(3600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 3000)
        #expect(server.listened == 3000)
    }

    /// A book deleted on the server, or closed to this person, was sent again every time.
    @Test(arguments: [500, 403]) func whatTheServerNeverTakesIsKeptAndTriedOnceADay(status: Int) async throws {
        server.addBook("gone", tracks: [5000])
        server.signal = false
        for book in ["gone", "book"] {
            try phone.download(book)
            await phone.player.play(book)
            await phone.hear(60)
            await phone.player.stop()
        }
        server.signal = true
        server.refuseLocal("gone", with: status)
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 60)
        #expect(await phone.playback.report().refused.isEmpty)
        for _ in 0..<9 { await phone.comesToTheFront() }
        #expect(server.localsRefused.count == 3)
        #expect(await phone.playback.report().refused.map(\.title) == ["Three Parts"])
        clock.advance(86400)
        for _ in 0..<5 { await phone.comesToTheFront() }
        #expect(server.localsRefused.count == 4)
        server.refuseLocal("gone", with: nil)
        clock.advance(86400)
        await phone.comesToTheFront()
        #expect(server.time(in: "gone") == 60)
        #expect(await phone.playback.report().refused.isEmpty)
    }

    /// A server in trouble for a while is not a refusal.
    @Test func aBrokenServerGetsTheListeningAsSoonAsItWorks() async throws {
        server.signal = false
        try phone.download("book")
        await phone.player.play("book")
        await phone.hear(60)
        await phone.player.stop()
        server.signal = true
        server.refuseLocal("book", with: 502)
        for _ in 0..<9 { await phone.comesToTheFront() }
        server.refuseLocal("book", with: nil)
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 60)
    }

    /// L11: signing in as someone else deleted what the first person had heard.
    @Test func eachPersonsListeningWaitsForThem() async throws {
        server.set(1000, in: "book", for: "u1")
        server.set(50, in: "book", for: "u2")
        try phone.download("book")
        phone.loadLibrary("book")
        server.signal = false
        await phone.player.play("book")
        await phone.hear(2400)
        await phone.player.stop()
        server.signal = true
        await phone.relaunch(as: "u2")
        #expect(server.time(in: "book", for: "u2") == 50)
        #expect(server.time(in: "book", for: "u1") == 1000)
        await phone.relaunch(as: "u1")
        #expect(server.time(in: "book", for: "u1") == 3400)
        #expect(server.time(in: "book", for: "u2") == 50)
    }

    /// L13: a finished download started at its last second.
    @Test func aFinishedBookStartsAgainOffline() async throws {
        server.set(72000, in: "book", finished: true)
        try phone.download("book")
        phone.loadLibrary("book")
        server.signal = false
        clock.advance(60)
        await phone.player.play("book")
        #expect(phone.player.elapsed == 0)
        await phone.hear(60)
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 60)
        #expect(server.row("book")?.isFinished == false)
    }

    /// The server never marks a book finished on the first place it gets.
    @Test func aBookHeardToItsEndOfflineIsFinished() async throws {
        server.addBook("short", tracks: [40, 50])
        server.signal = false
        try phone.download("short")
        await phone.player.play("short")
        await phone.hear(90)
        #expect(phone.player.session == nil)
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "short") == 90)
        #expect(server.row("short")?.isFinished == true)
        #expect(server.listened == 90)
    }

    /// D5: a downloaded book waited for a broken or slow server. This one takes an hour to answer.
    @Test(.timeLimit(.minutes(5)), arguments: [502, nil]) func aDownloadedBookPlaysWhenTheServerIsBroken(status: Int?) async throws {
        try phone.download("book")
        server.answerPlay(of: "book", status.map { .error(.server($0)) } ?? .never)
        await phone.player.play("book")
        #expect(phone.player.isPlaying)
        #expect(phone.engine.loaded.allSatisfy { $0.isFileURL })
        await phone.hear(30)
        await phone.player.stop()
        #expect(server.time(in: "book") == 30)
    }

    @Test(arguments: [403, 404]) func aRefusalIsNotPlayedAround(status: Int) async throws {
        try phone.download("book")
        server.answerPlay(of: "book", .error(.server(status)))
        await phone.player.play("book")
        #expect(phone.player.session == nil)
        #expect(phone.player.failure == "Couldn't play this book.")
    }

    /// L1: when no audio loaded, the engine named a place of its own, and that went to the server.
    @Test(arguments: [([72000], 36000), ([10000, 10000, 10000], 12000)] as [([Double], Double)])
    func audioThatDoesNotLoadLeavesThePlaceAlone(tracks: [Double], place: Double) async {
        server.addBook("missing", tracks: tracks)
        server.set(place, in: "missing")
        phone.engine.hasAudio = false
        await phone.player.play("missing")
        await phone.hear(8)
        await phone.player.handle(.failed(0))
        await phone.hear(8)
        await phone.player.handle(.failed(0))
        await phone.player.pause()
        #expect(phone.player.elapsed == place)
        #expect(server.time(in: "missing") == place)
        #expect(server.listened == 0)
        #expect(phone.player.failure == "Couldn't play this book.")
    }

    /// The player's menu removes the download of the book playing. What the system has open plays on, and where a file is
    /// missed the play goes on from the server.
    @Test(arguments: [([72000], 40000), ([10000, 10000, 52000], 9990)] as [([Double], Double)])
    func aDownloadRemovedWhilePlayingGoesOnFromTheServer(tracks: [Double], place: Double) async throws {
        server.addBook("here", tracks: tracks)
        server.set(place, in: "here")
        try phone.download("here")
        await phone.player.play("here")
        #expect(phone.engine.loaded.allSatisfy { $0.isFileURL })
        await phone.hear(5)
        try phone.store.delete("here")
        await phone.hear(10)
        await phone.player.handle(.failed(tracks.count == 1 ? 0 : 1))
        #expect(phone.player.isPlaying && phone.player.failure == nil && phone.engine.loaded.allSatisfy { !$0.isFileURL })
        await phone.hear(20)
        await phone.player.stop()
        #expect(server.time(in: "here") == place + 35 && server.listened == 35)
    }

    /// The same with no signal: it stops and says why, and Play goes on at the place once there is one.
    @Test func aDownloadRemovedWithNoSignalKeepsThePlace() async throws {
        server.set(1000, in: "book")
        try phone.download("book")
        phone.loadLibrary("book")
        server.signal = false
        await phone.player.play("book")
        await phone.hear(10)
        try phone.store.delete("book")
        await phone.player.handle(.failed(0))
        #expect(!phone.player.isPlaying && phone.player.failure?.contains("No connection") == true && phone.player.elapsed == 1010)
        server.signal = true
        await phone.player.play("book")
        #expect(phone.player.isPlaying && phone.player.elapsed == 1010 && phone.player.failure == nil)
        await phone.player.stop()
    }

    /// Nothing said why, and it was tried again for nothing.
    @Test func aFileTypeThatCannotPlaySaysSo() async {
        server.addBook("old", tracks: [5000], type: "audio/x-ms-wma")
        server.set(700, in: "old")
        await phone.player.play("old")
        await phone.player.handle(.cannotPlay(0))
        #expect(phone.player.failure == "This device can't play this book's type of audio file (WMA). MP3 and M4B files play.")
        #expect(!phone.player.isPlaying)
        #expect(server.playsOpened.count == 1 && server.time(in: "old") == 700)
    }

    @Test func aFailureOfAnUnusualTypeNamesTheType() async {
        server.addBook("old", tracks: [5000], type: "audio/ogg")
        await phone.player.play("old")
        await phone.player.handle(.failed(0))
        #expect(phone.player.isPlaying && server.playsOpened.count == 2)
        await phone.player.handle(.failed(0))
        #expect(phone.player.failure?.contains("(OGG)") == true)
    }

    /// L8: silence counted as listening and kept sending the old place.
    @Test func silenceAfterAnInterruptionSendsNothing() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        phone.player.setSleep(.remaining(600))
        phone.engine.playing = false
        await phone.player.handle(.stopped)
        await phone.player.settled()
        #expect(!phone.player.isPlaying)
        #expect(server.time(in: "book") == 3600)
        clock.advance(5)
        server.set(7200, in: "book")
        await phone.hear(60)
        #expect(server.time(in: "book") == 7200)
        #expect(server.listened == 10)
        #expect(phone.player.sleep == .remaining(600))
    }

    @Test func waitingForAudioIsNotListening() async {
        server.set(3600, in: "book")
        await phone.player.play("book")
        phone.engine.isStalled = true
        await phone.hear(60)
        #expect(phone.player.isPlaying && phone.player.isWaiting)
        await phone.player.pause()
        #expect(server.listened == 0)
        #expect(server.playsOpened.count == 1 && server.booksSynced.isEmpty)
    }

    /// L9: after two failures Play said playing, in silence, for good.
    @Test func aStreamThatFailedPlaysAgainWhenAsked() async {
        server.set(485, in: "book")
        await phone.player.play("book")
        await phone.hear(15)
        server.signal = false
        phone.engine.hasAudio = false
        await phone.player.handle(.failed(0))
        #expect(!phone.player.isPlaying && phone.player.elapsed == 500)
        await phone.player.resume()
        #expect(!phone.player.isPlaying)
        server.signal = true
        phone.engine.hasAudio = true
        await phone.player.resume()
        #expect(phone.player.elapsed == 500)
        #expect(server.playsOpened.count == 2)
        await phone.hear(15)
        #expect(server.time(in: "book") == 515)
        #expect(server.playsOpened.count == 2)
    }

    @Test func aSecondFailureMuchLaterIsTriedAgainToo() async {
        await phone.player.play("book")
        await phone.player.handle(.failed(0))
        await phone.hear(60)
        await phone.player.handle(.failed(0))
        #expect(phone.player.isPlaying)
        #expect(server.playsOpened.count == 3)
        #expect(phone.player.elapsed == 60)
    }

    @Test func pausingWhileAFailedStreamReopensKeepsThePlace() async {
        server.set(485, in: "book")
        await phone.player.play("book")
        await phone.hear(15)
        async let failing: Void = phone.player.handle(.failed(0))
        await Task.yield()
        await phone.player.pause()
        await failing
        #expect(!phone.player.isPlaying && !phone.engine.playing)
        await phone.player.resume()
        await phone.hear(15)
        #expect(server.time(in: "book") == 515)
    }

    /// L5: a paused phone went on from its old place and overwrote the tablet's.
    @Test func aPausedPhoneGoesOnFromWhereTheTabletGotTo() async {
        let tablet = Phone(server, clock, name: "tablet")
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        #expect(server.time(in: "book") == 3600)
        await tablet.player.play("book")
        await tablet.hear(7200)
        await tablet.player.stop()
        await phone.player.resume()
        #expect(phone.player.isPlaying && phone.player.elapsed == 10800)
        #expect(phone.engine.place.offset == 10800)
        await phone.hear(15)
        #expect(server.time(in: "book") == 10815)
    }

    @Test(arguments: [true, false]) func stoppingAPausedPhoneLeavesTheTabletsPlace(playsAnother: Bool) async {
        server.addBook("another", tracks: [5000])
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        clock.advance(3600)
        server.set(10800, in: "book")
        if playsAnother { await phone.player.play("another") } else { await phone.player.stop() }
        #expect(server.time(in: "book") == 10800)
        #expect(server.listened == 10)
    }

    /// What could not be sent as the phone paused is old by the time it can be.
    @Test func aPauseThatNeverGotThroughDoesNotOverwriteTheTablet() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        server.signal = false
        await phone.hear(10)
        await phone.player.pause()
        clock.advance(30)
        server.set(10800, in: "book")
        clock.advance(30)
        server.signal = true
        await phone.player.stop()
        #expect(server.time(in: "book") == 10800)
        #expect(server.listened == 10)
    }

    @Test func aLongPauseWithNothingNewElsewhereGoesOnFromHere() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        clock.advance(3600)
        await phone.player.resume()
        #expect(phone.player.elapsed == 3600 && phone.engine.seeks.isEmpty)
        await phone.player.pause()
        clock.advance(3600)
        server.signal = false
        await phone.player.resume()
        #expect(phone.player.isPlaying && phone.player.elapsed == 3600)
    }

    /// Pause pressed again, or while the server is being asked, does not make the old place new.
    @Test func pausingAgainStillFindsTheTabletsPlace() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        clock.advance(3600)
        server.set(10800, in: "book")
        await phone.player.pause()
        async let resuming: Void = phone.player.resume()
        await Task.yield()
        await phone.player.pause()
        await resuming
        await phone.player.pause()
        await phone.player.resume()
        await phone.hear(15)
        #expect(server.time(in: "book") == 10815)
    }

    @Test func aPlaceSentWhilePausedIsNoLongerOnlyHere() async {
        await phone.player.play("book")
        server.signal = false
        await phone.hear(20)
        await phone.player.pause()
        #expect(phone.player.isPlaceOnDeviceOnly)
        server.signal = true
        await phone.comesToTheFront()
        await phone.hear(1)
        #expect(!phone.player.isPlaceOnDeviceOnly)
        #expect(server.time(in: "book") == 20)
    }

    /// The server keeps "finished, at the end" until a replay's first place arrives.
    @Test func pausingTheStartOfAReplayDoesNotJumpToTheEnd() async {
        server.set(72000, in: "book", finished: true)
        clock.advance(60)
        await phone.player.play("book")
        await phone.player.pause()
        clock.advance(120)
        await phone.player.resume()
        #expect(phone.player.elapsed == 0)
    }

    @Test func movingWhileTheServerIsAskedWins() async {
        server.set(3600, in: "book")
        await phone.player.play("book")
        await phone.player.pause()
        clock.advance(120)
        server.set(10800, in: "book")
        async let resuming: Void = phone.player.resume()
        await Task.yield()
        phone.player.seek(to: 50)
        await resuming
        #expect(phone.player.isPlaying && phone.player.elapsed == 50)
    }

    /// L7: a restarted server forgets its sessions, and every sync after that was refused.
    @Test func aServerRestartMidBookLosesNothing() async throws {
        server.set(7200, in: "book")
        try phone.download("book")
        await phone.player.play("book")
        server.restart()
        await phone.hear(3600)
        #expect(server.time(in: "book") == 10800)
        #expect(server.playsOpened.count == 2)
        #expect(server.listened == 3600)
        #expect(phone.engine.loads == 1)
    }

    @Test func aStreamGoesOnFromTheNewSession() async {
        server.set(7200, in: "book")
        await phone.player.play("book")
        server.restart()
        await phone.hear(30)
        #expect(phone.engine.loaded.first?.path().contains("session-2") == true)
        #expect(phone.player.isPlaying && phone.engine.playing && phone.player.elapsed == 7230)
        #expect(server.time(in: "book") == 7230)
    }

    /// D8: the slower of two taps won on the phone, with a session the server had closed.
    @Test func theLaterOfTwoTapsWins() async throws {
        server.addBook("slow", tracks: [5000])
        server.answerPlay(of: "slow", .late)
        async let first: Void = phone.player.play("slow")
        while server.playsOpened.isEmpty { await Task.yield() }
        await phone.player.play("book")
        await first
        #expect(phone.player.session?.libraryItemId == "book")
        await phone.hear(30)
        await phone.player.stop()
        #expect(Set(server.booksSynced) == ["book"])
        #expect(server.time(in: "book") == 30)
    }

    // MARK: Slow, not gone

    /// Another device moves the book, this one having last known it at `place`.
    private func tabletGoes(to place: Double) {
        clock.advance(7200)
        server.set(place, in: "book")
        clock.advance(600)
    }

    @Test func aHeldPlaceDoesNotBeatANewerOneThatCouldNotBeRead() async {
        server.set(1000, in: "book")
        await phone.player.play("book")
        server.signal = false
        await phone.hear(4000)
        await phone.player.stop()
        tabletGoes(to: 10800)
        server.signal = true
        server.slow = [.place, .local]
        await phone.player.play("book")
        #expect(phone.player.elapsed == 10800)
        await phone.hear(15)
        #expect(server.time(in: "book")! >= 10800)
    }

    @Test func aHeldPlaceIsKeptWhenNobodyMovedTheBook() async {
        server.set(1000, in: "book")
        await phone.player.play("book")
        server.signal = false
        await phone.hear(4000)
        await phone.player.stop()
        clock.advance(600)
        server.signal = true
        server.slow = [.place, .local]
        await phone.player.play("book")
        #expect(phone.player.elapsed == 5000)
        await phone.hear(15)
        #expect(server.time(in: "book") == 5015)
    }

    @Test func resumingWhileTheServerIsSlowMovesToItsPlaceLater() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        tabletGoes(to: 10800)
        server.slow = [.place]
        await phone.player.resume()
        #expect(phone.player.isPlaying && phone.player.elapsed == 3600)
        await phone.hear(15)
        #expect(phone.player.isPlaying && phone.player.elapsed >= 10800)
        #expect(phone.player.movedFrom.map { abs($0 - 3610) <= 15 } == true)
        #expect(server.time(in: "book")! >= 10800)
        phone.player.goBack()
        await phone.hear(15)
        #expect(phone.player.movedFrom == nil)
        #expect(server.time(in: "book")! < 3700)
    }

    /// The other device heard the book to its end. A phone playing on jumped to 0:00, and the book was
    /// no longer finished.
    @Test(arguments: [true, false]) func aBookFinishedElsewherePlaysOnHere(slow: Bool) async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        clock.advance(7200)
        server.set(72000, in: "book", finished: true)
        clock.advance(600)
        if slow { server.slow = [.place] }
        await phone.player.resume()
        await phone.hear(30)
        server.slow = []
        await phone.hear(30)
        #expect(phone.player.isPlaying && phone.player.elapsed == 3660 && phone.player.movedFrom == nil)
        await phone.player.stop()
        // A minute is not enough to say the book is being heard again.
        #expect(server.row("book")?.isFinished == true && server.time(in: "book") == 72000)
        #expect(server.listened == 70)
        #expect(phone.store.listening.records().isEmpty)
    }

    @Test func fiveMinutesOfABookFinishedElsewhereCount() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        clock.advance(7200)
        server.set(72000, in: "book", finished: true)
        clock.advance(600)
        await phone.player.resume()
        await phone.hear(330)
        #expect(phone.player.elapsed == 3930)
        await phone.player.stop()
        #expect(server.time(in: "book") == 3930 && server.row("book")?.isFinished == false)
    }

    /// The other device's newer place was half a second from the one this phone last sent, which
    /// passed for nobody having moved the book. Found by random seed 6527.
    @Test func aNewerPlaceCloseToTheLastOneSentStands() async {
        server.set(1000, in: "book")
        await phone.player.play("book")
        await phone.hear(30)
        await phone.player.pause()
        server.signal = false
        await phone.player.resume()
        await phone.hear(1000)
        await phone.player.stop()
        clock.advance(600)
        server.set(1030.5, in: "book")
        clock.advance(600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 1030.5)
    }

    /// The server took its time to say where the book was, and five minutes had been heard here by
    /// then. The listener was sent back all the same.
    @Test func anAnswerThatComesAfterFiveMinutesMovesNobody() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        tabletGoes(to: 10800)
        server.placesToTell = 0
        let asked = server.questions
        await phone.player.resume()
        await phone.hearOn(10)
        // The first answer comes, and the question asked after it is answered once all of this is heard.
        server.placesToTell = 1
        while server.questions < asked + 2 { try? await Task.sleep(for: .milliseconds(2)) }
        await phone.hearOn(390)
        server.placesToTell = nil
        await phone.player.settled()
        await phone.player.pause()
        #expect(phone.player.elapsed == 4000 && phone.player.movedFrom == nil)
        #expect(server.time(in: "book") == 4000)
    }

    /// Each sitting was under five minutes, so the tablet's older place stood.
    @Test(arguments: [(10.0, 1400.0), (120, 10800)]) func twoShortSittingsAddUp(apart: Double, ends: Double) async throws {
        server.set(1000, in: "book")
        try phone.download("book")
        phone.loadLibrary("book")
        server.signal = false
        tabletGoes(to: 10800)
        for _ in 0..<2 {
            await phone.player.play("book")
            await phone.hear(200)
            await phone.player.stop()
            clock.advance(apart)
        }
        clock.advance(3600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == ends)
        #expect(server.listened == 400)
    }

    /// Two hours ahead, this phone's own stamp hid every newer place.
    @Test(arguments: [-7200.0, 0, 7200]) func theLibraryShowsTheNewerPlaceWhateverTheClocksSay(ahead: Double) async {
        server.clockAhead = ahead
        server.set(1000, in: "book")
        let store = phone.store
        let library = LibraryModel(api: Shelf(server: server), defaults: MemoryDefaults())
        library.onProgress = { store.noteServerPlaces($0, for: "u1") }
        library.placeHere = { store.place(of: $0) }
        phone.player.onPlace = { library.note($0) }
        await library.load()
        await phone.player.play("book")
        await phone.hear(320)
        await phone.player.pause()
        await library.refreshPlaces()
        #expect(library.progress["book"]?.currentTime == 1320)
        tabletGoes(to: 10800)
        await library.refreshPlaces()
        #expect(library.progress["book"]?.currentTime == 10800)
        // Heard with no signal, and shown until the server has it.
        await phone.player.resume()
        server.signal = false
        await phone.hear(30)
        await phone.player.pause()
        await library.refreshPlaces()
        #expect(library.progress["book"]?.currentTime == phone.player.elapsed)
    }

    /// The library must not go on showing the place this device was at before.
    @Test func theLibraryHearsOfTheMove() async {
        server.set(3590, in: "book")
        var told: [MediaProgress] = []
        phone.player.onPlace = { told.append($0) }
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        tabletGoes(to: 10800)
        server.slow = [.place]
        await phone.player.resume()
        await phone.hearOn(18)
        await phone.player.settled()
        await phone.player.pause()
        #expect(told.last?.currentTime == 10800)
        #expect(told.last?.lastUpdate == server.row("book")?.updatedAt)
    }

    /// Seconds heard here before the move are not seconds heard there.
    @Test func movingToAnotherDevicesPlaceClaimsNothing() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        tabletGoes(to: 10800)
        let row = server.row("book")
        server.slow = [.place]
        await phone.player.resume()
        await phone.hearOn(18)
        await phone.player.settled()
        #expect(phone.player.elapsed == 10800)
        await phone.player.pause()
        #expect(server.row("book")?.updatedAt == row?.updatedAt)
        #expect(server.listened == 28)
    }

    @Test func aDownloadedBookStartedWhileTheServerIsSlowMovesToItsPlaceLater() async throws {
        server.set(3600, in: "book")
        try phone.download("book")
        phone.loadLibrary("book")
        tabletGoes(to: 10800)
        server.slow = [.play]
        await phone.player.play("book")
        #expect(phone.player.isPlaying)
        await phone.hear(15)
        #expect(phone.player.elapsed >= 10800)
        #expect(server.time(in: "book")! >= 10800)
    }

    /// Five minutes heard here is somebody listening here.
    @Test(arguments: [(299.0, 10800.0), (300, 3900)]) func howMuchWasHeardDecides(heard: Double, place: Double) async throws {
        server.set(3600, in: "book")
        try phone.download("book")
        phone.loadLibrary("book")
        server.signal = false
        clock.advance(60)
        await phone.player.play("book")
        await phone.hear(Int(heard) - 1)
        server.set(10800, in: "book")
        server.signal = true
        await phone.hear(1)
        await phone.player.pause()
        #expect(server.time(in: "book") == place)
        #expect(server.listened == heard)
    }

    @Test func aSkipAfterALongPauseStartsFromTheServersPlace() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        tabletGoes(to: 10800)
        phone.player.skip(by: 30)
        await phone.player.settled()
        #expect(phone.player.elapsed == 10830)
        #expect(server.time(in: "book") == 10830)
    }

    @Test func aSkipAfterALongPauseWaitsForASlowServer() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        tabletGoes(to: 10800)
        server.slow = [.place]
        phone.player.skip(by: 30)
        await phone.player.settled()
        #expect(phone.player.elapsed == 10830)
        await phone.player.stop()
        #expect(server.time(in: "book") == 10830)
    }

    @Test func choosingAChapterAfterALongPauseGoesThere() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        await phone.player.pause()
        tabletGoes(to: 10800)
        phone.player.seek(to: 500)
        await phone.player.settled()
        #expect(phone.player.elapsed == 500 && server.time(in: "book") == 500)
    }

    /// A stream with no sound for an hour is as good as paused.
    @Test func aLongStallIsALongPause() async {
        server.set(3590, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        phone.engine.isStalled = true
        await phone.hear(10)
        tabletGoes(to: 10800)
        await phone.player.tick()
        phone.engine.isStalled = false
        await phone.hear(20)
        await phone.player.pause()
        #expect(server.time(in: "book")! >= 10800)
    }

    /// A long listen and then a short one, both held: the short one went on from the long one.
    @Test func aShortPlayAfterALongOneHeldOfflineCountsToo() async {
        server.set(1000, in: "book")
        await phone.player.play("book")
        await phone.hear(15)
        server.signal = false
        await phone.hear(1000)
        await phone.player.pause()
        clock.advance(7200)
        await phone.player.resume()
        await phone.hear(100)
        await phone.player.stop()
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 2115)
        #expect(server.listened == 1115)
    }

    // MARK: Clocks

    @Test(arguments: [-10800.0, -600, 0, 600, 7200]) func whatWasHeardIsKeptWhateverTheClocksSay(ahead: Double) async throws {
        server.clockAhead = ahead
        server.set(1000, in: "book")
        try phone.download("book")
        phone.loadLibrary("book")
        clock.advance(60)
        await phone.player.play("book")
        await phone.hear(15)
        server.signal = false
        await phone.hear(3000)
        await phone.player.stop()
        await phone.player.play("book")
        #expect(phone.player.elapsed == 4015)
        await phone.player.stop()
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 4015)
        #expect(phone.store.listening.records().isEmpty)
    }

    /// Heard on the phone at noon, on the tablet at two: the tablet's stands, whatever the clocks say.
    @Test(arguments: [-10800.0, 0, 10800]) func theLaterListeningStandsWhateverTheClocksSay(ahead: Double) async throws {
        server.clockAhead = ahead
        server.set(1000, in: "book")
        await phone.player.play("book")
        await phone.hear(15)
        server.signal = false
        await phone.hear(3000)
        await phone.player.stop()
        tabletGoes(to: 2000)
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 2000)
        // And the other way round.
        await phone.player.play("book")
        await phone.hear(15)
        server.signal = false
        server.set(2500, in: "book")
        await phone.hear(3600)
        await phone.player.stop()
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 5615)
        #expect(server.listened == 6630)
    }

    /// Another person signed in while this one's play was still held: nothing of it may go out.
    @Test func aPlayLeftOverFromSomeoneElseSendsNothing() async {
        server.set(1000, in: "book")
        await phone.player.play("book")
        await phone.hear(10)
        phone.store.claim(for: "u2")
        await phone.player.pause()
        await phone.player.stop()
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 1000)
        #expect(server.booksSynced.isEmpty && server.listened == 0)
    }
}
