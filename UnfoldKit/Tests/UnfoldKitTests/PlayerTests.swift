import Foundation
import Testing
@testable import UnfoldKit

@MainActor
final class FakeAudioEngine: AudioEngine {
    var loaded: [URL] = []
    var position = TrackPosition(track: 0, offset: 0)
    var playing = false
    var seeks: [TrackPosition] = []
    var onEvent: ((AudioEngineEvent) -> Void)?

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

    func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession {
        let n = lock.withLock { opened += 1; return opened }
        return PlaybackSession(id: "s\(n)", libraryItemId: bookID, displayTitle: "Three Parts", displayAuthor: "Ben Example",
                               currentTime: startAt, duration: 180, audioTracks: Self.tracks)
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

    private func player() -> Player {
        Player(api: api, engine: engine, device: device, syncEvery: 15)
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
