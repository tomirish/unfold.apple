import Foundation
import Testing
@testable import UnfoldKit

@MainActor
final class FakeAudioEngine: AudioEngine {
    var loaded: [URL] = []
    var loads = 0
    var place = TrackPosition(track: 0, offset: 0)
    var position: TrackPosition? { hasAudio ? place : nil }
    /// False when nothing could be loaded.
    var hasAudio = true
    var isStalled = false
    var state: AudioEngineState { !playing ? .paused : isStalled || !hasAudio ? .waiting : .playing }
    var playing = false
    var seeks: [TrackPosition] = []
    var rate: Double = 1
    var isBoosted = false
    var onEvent: ((AudioEngineEvent) -> Void)?

    func setRate(_ rate: Double) { self.rate = rate }
    func setVoiceBoost(_ isOn: Bool) { isBoosted = isOn }
    /// What the volume was sent to, with how long it takes and whether there was sound.
    var volumes: [(to: Double, over: Double, heard: Bool)] = []
    var volume: Double { volumes.last?.to ?? 1 }
    func setVolume(_ volume: Double, over seconds: Double) { volumes.append((volume, seconds, state == .playing)) }

    /// Plays on, over the ends of the tracks. Answers with a track that ended.
    func advance(_ seconds: Double, lengths: [Double]) -> Int? {
        guard state == .playing, place.track < lengths.count else { return nil }
        place.offset += seconds * rate
        guard place.offset >= lengths[place.track] else { return nil }
        let ended = place.track
        if ended + 1 < lengths.count { place = TrackPosition(track: ended + 1, offset: place.offset - lengths[ended]) }
        return ended
    }

    func load(_ tracks: [URL], at position: TrackPosition) {
        loaded = tracks
        loads += 1
        place = position
    }
    func play() { playing = true }
    func pause() { playing = false }
    func seek(to position: TrackPosition) {
        seeks.append(position)
        place = position
    }
}

/// Says that the phone was shaken when the test does, and only while it is on.
@MainActor
final class FakeShakeSensor: ShakeSensor {
    var onShake: (() -> Void)?
    private(set) var isOn = false
    private(set) var starts = 0
    func start() {
        isOn = true
        starts += 1
    }
    func stop() { isOn = false }
    func shake() { if isOn { onShake?() } }
}

final class FakePlaybackAPI: PlaybackAPI, LocalSessionAPI, @unchecked Sendable {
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
    /// Syncs never answer.
    var hangSync = false
    var startAt: Double = 0

    var reports: [Report] { lock.withLock { log } }
    var opens: Int { lock.withLock { opened } }

    var bookTracks = tracks
    static let tracks = [AudioTrack(index: 1, duration: 50), AudioTrack(index: 2, duration: 60), AudioTrack(index: 3, duration: 70)]
    static let chapters = [Chapter(id: 0, start: 0, end: 50, title: "Part 1"), Chapter(id: 1, start: 50, end: 110, title: "Part 2"),
                           Chapter(id: 2, start: 110, end: 180, title: "Part 3")]
    var bookChapters = chapters

    func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession {
        let n = lock.withLock { opened += 1; return opened }
        return PlaybackSession(id: "s\(n)", libraryItemId: bookID, displayTitle: "Three Parts", displayAuthor: "Ben Example",
                               currentTime: startAt, duration: 180, audioTracks: bookTracks, chapters: bookChapters)
    }

    func sync(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        if lock.withLock({ failSync }) { throw ABSError.offline }
        if lock.withLock({ hangSync }) { try await Task.sleep(for: .seconds(3600)) }
        lock.withLock { startAt = currentTime }
        lock.withLock { log.append(Report(kind: "sync", session: session.id, currentTime: currentTime, timeListened: timeListened)) }
    }

    func close(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        lock.withLock { log.append(Report(kind: "close", session: session.id, currentTime: currentTime, timeListened: timeListened)) }
    }

    func close(_ session: PlaybackSession) async throws {
        lock.withLock { log.append(Report(kind: "close, no place", session: session.id, currentTime: 0, timeListened: 0)) }
    }

    func sendLocal(_ session: LocalSession) async throws { lock.withLock { startAt = session.currentTime } }
    func place(of bookID: String) async throws -> MediaProgress? { nil }
    func markFinished(_ bookID: String, at date: Double?) async throws {}
    func markUnfinished(_ bookID: String) async throws {}

    func trackURL(session: PlaybackSession, track: AudioTrack) -> URL {
        URL(string: "https://books.example.com/public/session/\(session.id)/track/\(track.index)")!
    }
}

/// A player with its real bookkeeping over a stand-in server, and a clock the test moves.
@MainActor
struct PlayerRig {
    let api = FakePlaybackAPI()
    let engine = FakeAudioEngine()
    let clock = TestClock()
    let settings = noRewind()
    let shake = FakeShakeSensor()
    let speeds: BookSpeeds
    let boosts: BookBoosts
    let sleep: SleepSettings

    init(defaults: UserDefaults = MemoryDefaults()) {
        speeds = BookSpeeds(defaults: defaults)
        boosts = BookBoosts(defaults: defaults)
        sleep = SleepSettings(defaults: defaults)
    }

    func player(engine other: FakeAudioEngine? = nil, syncEvery: Double = 15) -> Player {
        let clock = self.clock
        let playback = OfflinePlayback(remote: api, local: api, store: tempStore(), now: { clock.date })
        return Player(api: playback, engine: other ?? engine, device: testDevice, syncEvery: syncEvery, speeds: speeds, boosts: boosts,
                      settings: settings,
                      sleepSettings: sleep, shake: shake,
                      uptime: { clock.seconds }, now: { clock.date })
    }

    /// Plays on for some seconds, one tick each.
    func listen(_ player: Player, _ seconds: Int) async {
        for _ in 0..<seconds {
            clock.advance(1)
            await player.tick()
            await player.settled()
        }
    }
}

@MainActor
struct PlayerTests {
    let rig = PlayerRig()
    var api: FakePlaybackAPI { rig.api }
    var engine: FakeAudioEngine { rig.engine }

    private func player() -> Player { rig.player() }

    @Test func tellsEachPlaceItWritesDown() async {
        let player = player()
        var told: [MediaProgress] = []
        player.onPlace = { told.append($0) }
        await player.play("book")
        engine.place = TrackPosition(track: 1, offset: 20)
        await rig.listen(player, 3)
        await player.pause()
        #expect(told.map(\.currentTime) == [70] && told.first?.libraryItemId == "book" && told.first?.isFinished == false)
        #expect(told.first?.lastUpdate == rig.clock.milliseconds)
        await player.resume()
        await hearTheEnd(player)
        #expect(told.last?.isFinished == true && told.last?.currentTime == 180)
    }

    private func hearTheEnd(_ player: Player) async {
        engine.place = TrackPosition(track: 2, offset: 69)
        await rig.listen(player, 1)
        await player.handle(.trackEnded(2))
    }

    /// A file cut short ends at once when the place is past the cut. That made the book finished and
    /// cost the place.
    @Test func aPlacePastWhereTheAudioStopsIsKept() async {
        api.startAt = 130
        let player = player()
        await player.play("book")
        await player.handle(.trackEnded(2))
        await player.settled()
        #expect(player.elapsed == 130 && player.finished == nil && player.session != nil)
        #expect(!player.isPlaying && !player.isWaiting && !engine.playing)
        #expect(player.failure?.contains("ends early") == true)
        #expect(api.reports.isEmpty)
        // Play asks again: the file may have been mended.
        await player.resume()
        #expect(api.opens == 2 && player.isPlaying && player.elapsed == 130 && player.failure == nil)
    }

    @Test func listeningUpToWhereTheAudioStopsKeepsThatPlace() async {
        api.startAt = 111
        let player = player()
        await player.play("book")
        engine.place = TrackPosition(track: 2, offset: 25)
        await rig.listen(player, 3)
        await player.handle(.trackEnded(2))
        await player.settled()
        #expect(player.elapsed == 135 && player.finished == nil && !player.isPlaying)
        #expect(api.reports.map(\.currentTime) == [135])
        #expect(api.reports.first?.timeListened == 3)
    }

    /// The player went blank, with a Play button that did nothing.
    @Test func aBookHeardToItsEndCanBeHeardAgain() async {
        let player = player()
        await player.play("book")
        #expect(player.finished == nil)
        await hearTheEnd(player)
        #expect(player.session == nil)
        #expect(player.finished?.libraryItemId == "book" && player.finished?.displayTitle == "Three Parts")
        api.startAt = 0
        await player.play("book")
        #expect(player.finished == nil && player.isPlaying && player.elapsed == 0)
        await hearTheEnd(player)
        await player.stop()
        #expect(player.finished == nil)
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

    /// The player opened at 0:00 with a Pause button and nothing to hear.
    @Test func aBookWithNoAudioSaysSo() async {
        api.bookTracks = []
        let player = player()
        await player.play("book")
        #expect(player.session == nil && !player.isPlaying && !player.isWaiting && !engine.playing)
        #expect(player.failure == "This book has no audio.")
    }

    /// The system's audio started anew, and nothing that was loaded is there any more.
    @Test func anAudioResetPausesAndKeepsThePlace() async {
        let player = player()
        await player.play("book")
        player.setSpeed(1.5)
        engine.place = TrackPosition(track: 1, offset: 20)
        await rig.listen(player, 3)
        (engine.playing, engine.hasAudio, engine.place) = (false, false, TrackPosition(track: 0, offset: 0))
        await rig.listen(player, 1)
        engine.hasAudio = true
        await player.handle(.reset)
        await player.settled()
        #expect(!player.isPlaying && !player.isWaiting && !engine.playing && player.failure == nil && player.elapsed == 70)
        #expect(engine.loads == 2 && engine.position == TrackPosition(track: 1, offset: 20) && engine.rate == 1.5)
        #expect(api.reports.last?.currentTime == 70)
        await player.resume()
        #expect(player.isPlaying && engine.playing && player.elapsed == 70 && api.opens == 1)
    }

    @Test func anAudioResetWhilePausedLoadsTheBookAgain() async {
        let player = player()
        await player.handle(.reset)
        #expect(engine.loads == 0)
        api.startAt = 61.5
        await player.play("book")
        await player.pause()
        player.seek(to: 120)
        engine.place = TrackPosition(track: 0, offset: 0)
        await player.handle(.reset)
        #expect(!player.isPlaying && !engine.playing && engine.loads == 2 && engine.position == TrackPosition(track: 2, offset: 10))
    }

    @Test func syncsEvery15SecondsWhilePlaying() async {
        let player = player()
        await player.play("book")
        await rig.listen(player, 14)
        #expect(api.reports.isEmpty)
        await rig.listen(player, 1)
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
        await rig.listen(player, 4)
        await player.pause()
        #expect(!engine.playing && !player.isPlaying)
        #expect(api.reports.map(\.kind) == ["sync"])
        #expect(api.reports.first?.timeListened == 4)
    }

    @Test func aFailedSyncCarriesItsTimeIntoTheNext() async {
        let player = player()
        await player.play("book")
        api.failSync = true
        await rig.listen(player, 15)
        #expect(player.isPlaceOnDeviceOnly)
        api.failSync = false
        await rig.listen(player, 15)
        #expect(api.reports.map(\.timeListened) == [30])
        #expect(!player.isPlaceOnDeviceOnly)
    }

    @Test func stopClosesTheSession() async {
        let player = player()
        await player.play("book")
        await rig.listen(player, 3)
        await player.stop()
        #expect(api.reports.map(\.kind) == ["close"])
        #expect(api.reports.first?.timeListened == 3)
        #expect(player.session == nil && !player.isPlaying)
    }

    @Test func playingAnotherBookClosesTheFirst() async {
        let player = player()
        await player.play("one")
        await rig.listen(player, 1)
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

    @Test func theSliderCoversTheChapterPlaying() async {
        let player = player()
        await player.play("book")
        #expect(player.chapterSpan == 0...50)
        player.seek(to: 70)
        #expect(player.chapterSpan == 50...110)
        player.seek(to: 150)
        #expect(player.chapterSpan == 110...180)
        player.seek(to: 180)
        #expect(player.chapterSpan == 110...180)
    }

    /// The chapters lie over the files as they like: a move within one can land in another file.
    @Test func aMoveWithinAChapterCrossesAFile() async {
        api.bookChapters = [Chapter(id: 0, start: 0, end: 100, title: "One"), Chapter(id: 1, start: 100, end: 180, title: "Two")]
        api.startAt = 10
        let player = player()
        await player.play("book")
        #expect(player.chapterSpan == 0...100)
        player.seek(to: 90)
        #expect(engine.seeks == [TrackPosition(track: 1, offset: 40)])
        #expect(player.elapsed == 90 && player.chapterSpan == 0...100)
        await player.pause()
        #expect(api.reports.last?.currentTime == 90 && api.reports.last?.timeListened == 0)
    }

    /// Letting go at the end of the chapter jumped into the next, and in the last one finished the book.
    @Test func theSliderStaysInItsChapter() async {
        let player = player()
        await player.play("book")
        player.slide(to: 50, in: player.chapterSpan)
        #expect(player.elapsed == 49 && player.chapterIndex == 0)
        player.slide(to: 50, in: player.chapterSpan)
        #expect(engine.seeks.count == 1)
        // The sound has gone on into the second chapter under the finger, which is still on the first.
        player.seek(to: 60)
        player.slide(to: 20, in: 0...50)
        #expect(player.elapsed == 20)
        player.seek(to: 120)
        player.slide(to: 180, in: player.chapterSpan)
        #expect(player.elapsed == 169 && player.finished == nil && player.session != nil)
        #expect(!KnownPlace(time: player.elapsed, updatedAt: 0, isFinished: false).isAtEnd(of: player.duration))
        player.slide(to: 110, in: player.chapterSpan)
        #expect(player.elapsed == 110)
        player.slide(to: 180, in: nil)
        #expect(player.elapsed == 180)
    }

    /// Chapter marks can lie closer together than the slider holds back from a chapter's end.
    @Test func theSliderStaysInATinyChapter() async {
        api.bookChapters = [Chapter(id: 0, start: 0, end: 90, title: "One"), Chapter(id: 1, start: 90, end: 90.4, title: "Two"),
                            Chapter(id: 2, start: 90.4, end: 179.6, title: "Three"), Chapter(id: 3, start: 179.6, end: 180, title: "End")]
        let player = player()
        await player.play("book")
        player.seek(to: 90.2)
        player.slide(to: 90.4, in: player.chapterSpan)
        #expect(player.chapterIndex == 1)
        // The sound went on while the finger was still on the tiny chapter.
        player.seek(to: 95)
        player.slide(to: 90.4, in: 90...90.4)
        #expect(player.elapsed == 90 && player.chapterIndex == 1)
        player.seek(to: 179.8)
        player.slide(to: 180, in: player.chapterSpan)
        #expect(player.elapsed == 179.8 && player.chapterIndex == 3)
    }

    @Test func aBookWithOneChapterHasNoChapterToShow() async {
        api.bookChapters = [Chapter(id: 0, start: 0, end: 180, title: "All of It")]
        let player = player()
        await player.play("book")
        #expect(player.chapterSpan == nil)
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
        await hearTheEnd(player)
        #expect(api.reports.last == FakePlaybackAPI.Report(kind: "close", session: "s1", currentTime: 180, timeListened: 1))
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
    let rig = PlayerRig()
    var api: FakePlaybackAPI { rig.api }
    var engine: FakeAudioEngine { rig.engine }
    var speeds: BookSpeeds { rig.speeds }

    private func playing(at time: Double = 0) async -> Player {
        api.startAt = time
        let player = rig.player()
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
        let again = rig.player(engine: FakeAudioEngine())
        await again.play("book")
        #expect(again.speed == 1.5)
    }

    @Test func voiceBoostIsOffUntilSetAndKeptPerBook() async {
        let player = await playing()
        #expect(!player.hasVoiceBoost && !engine.isBoosted)
        player.setVoiceBoost(true)
        #expect(player.hasVoiceBoost && engine.isBoosted && player.isPlaying && engine.loads == 1 && engine.seeks.isEmpty)
        await player.play("other")
        #expect(!player.hasVoiceBoost && !engine.isBoosted)
        await player.play("book")
        #expect(player.hasVoiceBoost && engine.isBoosted)
        let again = FakeAudioEngine()
        await rig.player(engine: again).play("book")
        #expect(again.isBoosted)
    }

    @Test func timeLeftIsDividedBySpeed() async {
        let player = await playing(at: 60)
        player.setSpeed(2)
        #expect(player.timeLeft(from: player.elapsed, to: player.duration) == 60)
        #expect(player.chapterSpan.map { player.timeLeft(from: player.elapsed, to: $0.upperBound) } == 25)
        #expect(player.timeLeft(from: 120, to: 110) == 0)
    }

    @Test func speedStaysInRange() async {
        let player = await playing()
        player.setSpeed(9)
        #expect(player.speed == 3)
    }

    @Test func sleepTimerPausesWhenItRunsOut() async {
        let player = await playing()
        player.setSleep(.remaining(3))
        await rig.listen(player, 2)
        #expect(player.isPlaying && player.sleep == .remaining(1))
        await rig.listen(player, 1)
        #expect(!player.isPlaying && player.sleep == .off)
        #expect(api.reports.map(\.kind) == ["sync"])
    }

    /// D6: the clock used to wait for each sync, so on a weak signal the timer ran far too long.
    @Test(.timeLimit(.minutes(1))) func aSyncThatHangsDoesNotHoldUpTheSleepTimer() async {
        let player = await playing()
        api.hangSync = true
        player.setSleep(.remaining(30))
        for second in 1...30 {
            #expect(player.isPlaying)
            rig.clock.advance(1)
            engine.place.offset = Double(second)
            await player.tick()
        }
        #expect(!player.isPlaying && player.elapsed == 30)
    }

    @Test func aLateTickCountsTheTimeThatPassed() async {
        let player = await playing()
        player.setSleep(.remaining(30))
        rig.clock.advance(20)
        await player.tick()
        await player.settled()
        #expect(player.sleep == .remaining(10))
        #expect(api.reports.map(\.timeListened) == [20])
    }

    @Test func sleepTimerCountsOnlyWhilePlaying() async {
        let player = await playing()
        player.setSleep(.remaining(2))
        await player.pause()
        await rig.listen(player, 2)
        #expect(player.sleep == .remaining(2))
    }

    @Test func sleepAtEndOfChapter() async {
        let player = await playing(at: 45)
        player.sleep(atEndOf: 1)
        #expect(player.sleep == .endOfChapter(0))
        await rig.listen(player, 1)
        #expect(player.isPlaying)
        engine.place = TrackPosition(track: 1, offset: 0.5)
        await rig.listen(player, 1)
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
        #expect((sent.bodyJSON["deviceInfo"] as? [String: Any])?["clientName"] as? String == "AudioLibrary")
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
