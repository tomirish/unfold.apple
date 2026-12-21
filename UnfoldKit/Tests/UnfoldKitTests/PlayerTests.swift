import Foundation
import Testing
@testable import UnfoldKit

@MainActor
final class FakeAudioEngine: AudioEngine {
    var loaded: [URL] = []
    var position = TrackPosition(track: 0, offset: 0)
    var playing = false
    var seeks: [TrackPosition] = []
    var rate: Double = 1
    var onEvent: ((AudioEngineEvent) -> Void)?

    func setRate(_ rate: Double) { self.rate = rate }

    func load(_ tracks: [URL], at position: TrackPosition) {
        loaded = tracks
        self.position = position
    }
    func play() { playing = true }
    func pause() { playing = false }
    func seek(to position: TrackPosition) {
        seeks.append(position)
        self.position = position
    }
}

final class FakePlaybackAPI: PlaybackAPI, @unchecked Sendable {
    struct Report: Equatable {
        let kind: String
        let session: String
        let currentTime: Double
        let timeListened: Double
    }

    private let lock = NSLock()
    private var log: [Report] = []
    private var opened = 0
    var failSync = false
    var startAt: Double = 0

    var reports: [Report] { lock.withLock { log } }
    var opens: Int { lock.withLock { opened } }

    static let tracks = [AudioTrack(index: 1, duration: 50), AudioTrack(index: 2, duration: 60), AudioTrack(index: 3, duration: 70)]
    static let chapters = [Chapter(id: 0, start: 0, end: 50, title: "Part 1"), Chapter(id: 1, start: 50, end: 110, title: "Part 2"),
                           Chapter(id: 2, start: 110, end: 180, title: "Part 3")]

    func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession {
        let n = lock.withLock { opened += 1; return opened }
        return PlaybackSession(id: "s\(n)", libraryItemId: bookID, displayTitle: "Three Parts", displayAuthor: "Ben Example",
                               currentTime: startAt, duration: 180, audioTracks: Self.tracks, chapters: Self.chapters)
    }

    func sync(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        if lock.withLock({ failSync }) { throw ABSError.offline }
        lock.withLock { log.append(Report(kind: "sync", session: session.id, currentTime: currentTime, timeListened: timeListened)) }
    }

    func close(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        lock.withLock { log.append(Report(kind: "close", session: session.id, currentTime: currentTime, timeListened: timeListened)) }
    }

    func trackURL(session: PlaybackSession, track: AudioTrack) -> URL {
        URL(string: "https://books.example.com/public/session/\(session.id)/track/\(track.index)")!
    }
}

@MainActor
struct PlayerTests {
    let api = FakePlaybackAPI()
    let engine = FakeAudioEngine()
    let device = DeviceInfo(deviceId: "d", clientVersion: "0.1.0", model: "iPhone")

    let speeds = BookSpeeds(defaults: UserDefaults(suiteName: "unfold-player-\(UUID().uuidString)")!)

    private func player() -> Player {
        Player(api: api, engine: engine, device: device, syncEvery: 15, speeds: speeds)
    }

    @Test func opensASessionAndStartsAtItsCurrentTime() async {
        api.startAt = 61.5
        let player = player()
        await player.play("book")
        #expect(player.isPlaying && engine.playing)
        #expect(engine.loaded.count == 3)
        #expect(engine.loaded[1].absoluteString.hasSuffix("/public/session/s1/track/2"))
        #expect(engine.position == TrackPosition(track: 1, offset: 11.5))
        #expect(player.elapsed == 61.5)
    }

    @Test func syncsEvery15SecondsWhilePlaying() async {
        let player = player()
        await player.play("book")
        for _ in 0..<14 { await player.tick() }
        #expect(api.reports.isEmpty)
        await player.tick()
        #expect(api.reports.map(\.kind) == ["sync"])
        #expect(api.reports.first?.timeListened == 15)
    }

    @Test func timeListenedIsTimePlayedNotDistanceMoved() async {
        let player = player()
        await player.play("book")
        player.skip(by: 30)
        await player.pause()
        #expect(api.reports.last?.timeListened == 0)
        #expect(api.reports.last?.currentTime == 30)
    }

    @Test func pauseSyncsAtOnce() async {
        let player = player()
        await player.play("book")
        for _ in 0..<4 { await player.tick() }
        await player.pause()
        #expect(!engine.playing && !player.isPlaying)
        #expect(api.reports.map(\.kind) == ["sync"])
        #expect(api.reports.first?.timeListened == 4)
    }

    @Test func aFailedSyncCarriesItsTimeIntoTheNext() async {
        let player = player()
        await player.play("book")
        api.failSync = true
        for _ in 0..<15 { await player.tick() }
        api.failSync = false
        for _ in 0..<15 { await player.tick() }
        #expect(api.reports.map(\.timeListened) == [30])
    }

    @Test func stopClosesTheSession() async {
        let player = player()
        await player.play("book")
        for _ in 0..<3 { await player.tick() }
        await player.stop()
        #expect(api.reports.map(\.kind) == ["close"])
        #expect(api.reports.first?.timeListened == 3)
        #expect(player.session == nil && !player.isPlaying)
    }

    @Test func playingAnotherBookClosesTheFirst() async {
        let player = player()
        await player.play("one")
        await player.play("two")
        #expect(api.reports.map(\.kind) == ["close"])
        #expect(api.reports.first?.session == "s1")
        #expect(player.session?.libraryItemId == "two")
    }

    @Test func playingTheSameBookResumes() async {
        let player = player()
        await player.play("one")
        await player.pause()
        await player.play("one")
        #expect(api.opens == 1 && player.isPlaying)
    }

    @Test func aTrackEndingMovesOnWithoutAJump() async {
        let player = player()
        await player.play("book")
        await player.handle(.trackEnded(0))
        #expect(player.elapsed == 50)
        #expect(player.isPlaying)
        #expect(engine.seeks.isEmpty)
    }

    @Test func theScrubberCoversTheBookOrTheChapter() async {
        let player = player()
        await player.play("book")
        player.seek(to: 70)
        #expect(player.span(.book) == 0...180)
        #expect(player.span(.chapter) == 50...110)
        player.seek(to: 150)
        #expect(player.span(.chapter) == 110...180)
    }

    @Test func aFailedTrackReopensTheSessionOnce() async {
        let player = player()
        await player.play("book")
        player.seek(to: 70)
        await player.handle(.failed(1))
        #expect(api.opens == 2)
        #expect(player.isPlaying && player.elapsed == 70)
        await player.handle(.failed(1))
        #expect(api.opens == 2)
        #expect(!player.isPlaying)
        #expect(player.failure == "Couldn't play this book.")
    }

    @Test func endOfBookClosesAtTheEnd() async {
        let player = player()
        await player.play("book")
        await player.handle(.trackEnded(2))
        #expect(api.reports.last == FakePlaybackAPI.Report(kind: "close", session: "s1", currentTime: 180, timeListened: 0))
        #expect(!player.isPlaying)
    }

    @Test func seekingClampsToTheBook() async {
        let player = player()
        await player.play("book")
        player.seek(to: 500)
        #expect(player.elapsed == 180)
        player.skip(by: -1000)
        #expect(player.elapsed == 0)
    }
}

@MainActor
struct ListeningControlsTests {
    let api = FakePlaybackAPI()
    let engine = FakeAudioEngine()
    let speeds = BookSpeeds(defaults: UserDefaults(suiteName: "unfold-controls-\(UUID().uuidString)")!)

    private func playing(at time: Double = 0) async -> Player {
        api.startAt = time
        let player = Player(api: api, engine: engine, device: DeviceInfo(deviceId: "d", clientVersion: "0", model: "iPhone"),
                            speeds: speeds)
        await player.play("book")
        return player
    }

    @Test func knowsTheChapterPlaying() async {
        let player = await playing(at: 61.5)
        #expect(player.chapterIndex == 1)
        #expect(player.chapter?.title == "Part 2")
    }

    @Test func nextAndPreviousChapter() async {
        let player = await playing(at: 61.5)
        player.nextChapter()
        #expect(player.elapsed == 110)
        player.previousChapter()
        #expect(player.elapsed == 50)
        player.skip(by: 10)
        player.previousChapter()
        #expect(player.elapsed == 50)
        player.previousChapter()
        #expect(player.elapsed == 0)
        player.seek(to: 179)
        player.nextChapter()
        #expect(player.elapsed == 179)
    }

    @Test func speedIsKeptPerBook() async {
        let player = await playing()
        player.setSpeed(1.5)
        #expect(engine.rate == 1.5)
        #expect(speeds.speed(for: "book") == 1.5)
        #expect(speeds.speed(for: "other") == 1)
        let again = Player(api: api, engine: FakeAudioEngine(), device: DeviceInfo(deviceId: "d", clientVersion: "0", model: "iPhone"),
                           speeds: speeds)
        await again.play("book")
        #expect(again.speed == 1.5)
    }

    @Test func timeLeftIsDividedBySpeed() async {
        let player = await playing(at: 60)
        player.setSpeed(2)
        #expect(player.remainingAtSpeed == 60)
    }

    @Test func speedStaysInRange() async {
        let player = await playing()
        player.setSpeed(9)
        #expect(player.speed == 3)
    }

    @Test func sleepTimerPausesWhenItRunsOut() async {
        let player = await playing()
        player.setSleep(.remaining(3))
        await player.tick()
        await player.tick()
        #expect(player.isPlaying && player.sleep == .remaining(1))
        await player.tick()
        #expect(!player.isPlaying && player.sleep == .off)
        #expect(api.reports.map(\.kind) == ["sync"])
    }

    @Test func sleepTimerCountsOnlyWhilePlaying() async {
        let player = await playing()
        player.setSleep(.remaining(2))
        await player.pause()
        await player.tick()
        await player.tick()
        #expect(player.sleep == .remaining(2))
    }

    @Test func sleepAtEndOfChapter() async {
        let player = await playing(at: 45)
        player.sleepAtEndOfChapter()
        #expect(player.sleep == .endOfChapter(0))
        await player.tick()
        #expect(player.isPlaying)
        engine.position = TrackPosition(track: 1, offset: 0.5)
        await player.tick()
        #expect(!player.isPlaying && player.sleep == .off)
    }
}

struct PlayRequestTests {
    @Test func sendsDirectPlayDeviceInfoAndMimeTypes() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("play")) }
        let client = ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
                               transport: net)
        let session = try await client.openSession(for: "item1", device: DeviceInfo(deviceId: "d", clientVersion: "0.1.0", model: "iPhone"))
        let sent = try #require(net.requests.first)
        #expect(sent.path == "/api/items/item1/play" && sent.httpMethod == "POST")
        #expect(sent.bodyJSON["forceDirectPlay"] as? Bool == true)
        #expect((sent.bodyJSON["supportedMimeTypes"] as? [String])?.contains("audio/mpeg") == true)
        #expect((sent.bodyJSON["deviceInfo"] as? [String: Any])?["clientName"] as? String == "Unfold")
        #expect(session.audioTracks.map(\.index) == [1, 2, 3])
        #expect(abs(session.duration - 180.114286) < 0.001)
    }

    @Test func trackURLIsThePublicSessionRoute() throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }
        let client = ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(), transport: net), transport: net)
        let session = PlaybackSession(id: "abc", libraryItemId: "i", displayTitle: nil, displayAuthor: nil,
                                      currentTime: 0, duration: 10, audioTracks: [AudioTrack(index: 2, duration: 10)])
        let url = client.trackURL(session: session, track: session.audioTracks[0])
        #expect(url.absoluteString == "https://books.example.com/public/session/abc/track/2")
        #expect(url.query() == nil)
    }

    @Test func syncSendsTimeListenedAndDuration() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }
        let client = ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
                               transport: net)
        let session = PlaybackSession(id: "abc", libraryItemId: "i", displayTitle: nil, displayAuthor: nil,
                                      currentTime: 0, duration: 99, audioTracks: [])
        try await client.sync(session, currentTime: 12, timeListened: 15)
        let sent = try #require(net.requests.first)
        #expect(sent.path == "/api/session/abc/sync")
        #expect(sent.bodyJSON["timeListened"] as? Double == 15)
        #expect(sent.bodyJSON["duration"] as? Double == 99)
    }
}
