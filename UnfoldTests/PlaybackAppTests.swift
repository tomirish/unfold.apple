import AVFoundation
import Foundation
import MediaPlayer
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// Seconds of silence in a file AVFoundation can play.
private func audioFile(seconds: Double) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
    let frames = AVAudioFrameCount(seconds * 8000)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    return url
}

private let noFile = FileManager.default.temporaryDirectory.appending(path: "missing.mp3")

/// Waits until something is so, for ten seconds at most.
@MainActor private func becomesTrue(_ check: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if check() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return check()
}

@MainActor
@Suite(.serialized)
struct AudioEngineTests {
    private let engine = AVQueueAudioEngine()

    private func events() -> () -> [AudioEngineEvent] {
        final class Log { var all: [AudioEngineEvent] = [] }
        let log = Log()
        engine.onEvent = { log.all.append($0) }
        return { log.all }
    }

    #if targetEnvironment(simulator)
    @Test func aSimulatorPlaysWithoutASound() async throws {
        engine.load([try audioFile(seconds: 20)], at: TrackPosition(track: 0, offset: 5))
        engine.play()
        #expect(await becomesTrue { (engine.position?.offset ?? 0) > 5.5 })
        #expect(engine.isMuted)
        engine.pause()
    }
    #endif

    @Test func audioThatDoesNotLoadIsReportedAndHasNoPlace() async throws {
        let seen = events()
        engine.load([noFile, try audioFile(seconds: 20)], at: TrackPosition(track: 0, offset: 5))
        engine.play()
        #expect(await becomesTrue { !seen().isEmpty })
        #expect(seen() == [.failed(0)])
        #expect(engine.position == nil)
        try await Task.sleep(for: .seconds(1))
        #expect(engine.position == nil)
        engine.pause()
    }

    /// Remove Download in the player's menu: the file playing is heard out, a jump in it too.
    @Test func aFileDeletedWhileItPlaysIsHeardOut() async throws {
        let seen = events(), files = [try audioFile(seconds: 8), try audioFile(seconds: 8)]
        engine.load(files, at: TrackPosition(track: 0, offset: 0))
        engine.play()
        #expect(await becomesTrue { (engine.position?.offset ?? 0) > 0.5 })
        for file in files { try FileManager.default.removeItem(at: file) }
        try await Task.sleep(for: .seconds(1))
        engine.seek(to: TrackPosition(track: 0, offset: 5))
        #expect(await becomesTrue { (engine.position?.offset ?? 0) > 5.5 })
        #expect(seen().isEmpty)
        #expect(await becomesTrue { !seen().isEmpty })
        #expect(seen().first == .trackEnded(0))
        engine.pause()
    }

    @Test func aFileOfAKindItCannotPlaySaysSo() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wma")
        try (Data([0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11, 0xA6, 0xD9, 0x00, 0xAA, 0x00, 0x62, 0xCE, 0x6C]) + Data(count: 200_000)).write(to: url)
        let seen = events()
        engine.load([url], at: TrackPosition(track: 0, offset: 0))
        engine.play()
        #expect(await becomesTrue { !seen().isEmpty })
        #expect(seen() == [.cannotPlay(0)])
        engine.pause()
    }

    /// Frames of silent MP3, 38 to the second.
    private func frames(_ count: Int, _ index: UInt8, _ rate: Int) -> Data {
        let frame = Data([0xFF, 0xFB, index << 4, 0xC4]) + Data(count: 144_000 * rate / 44100 - 4)
        return (0..<count).reduce(into: Data()) { all, _ in all += frame }
    }

    /// Two minutes of silence, the first at 128 kbit/s and the second at 32, with nothing in the
    /// file to say so: a guess from its start and its size comes out far too short.
    @Test func aVariableRateFileOnThisDeviceKeepsItsTimes() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp3")
        try (frames(2297, 9, 128) + frames(2297, 1, 32)).write(to: url)
        let length = try await AVQueueAudioEngine.asset(for: url).load(.duration).seconds
        #expect(abs(length - 120) < 0.5)
    }

    /// The first frame says a minute of audio, and the file stops after three seconds. The player
    /// used to go on in silence for the rest of the minute.
    @Test func aFileCutShortEndsWhereItsAudioDoes() async throws {
        func number(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
        let silence = frames(1, 9, 128), count = 2297
        var first = silence
        first.replaceSubrange(21..<37, with: Data("Info".utf8) + number(3) + number(count) + number(count * silence.count))
        let tag = Data("ID3".utf8) + Data([4, 0, 0, 0, 0, 2, 0]) + Data(count: 256)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp3")
        try (tag + first + frames(115, 9, 128)).write(to: url)
        let seen = events()
        engine.load([url], at: TrackPosition(track: 0, offset: 0))
        engine.play()
        #expect(await becomesTrue { seen() == [.trackEnded(0)] })
        engine.pause()
    }

    @Test func startsWhereItIsTold() async throws {
        engine.load([try audioFile(seconds: 20), try audioFile(seconds: 20)], at: TrackPosition(track: 1, offset: 12))
        #expect(engine.position == nil)
        #expect(await becomesTrue { engine.position != nil })
        let place = try #require(engine.position)
        #expect(place.track == 1 && abs(place.offset - 12) < 0.5)
        engine.seek(to: TrackPosition(track: 0, offset: 3))
        #expect(await becomesTrue { engine.position?.track == 0 })
        #expect(abs(try #require(engine.position).offset - 3) < 0.5)
        #expect(engine.state == .paused)
    }

    /// The sleep timer's fade: a slope, not a step, that goes on where the last one had got to.
    @Test func theVolumeGoesDownInSmallSteps() async throws {
        engine.load([try audioFile(seconds: 20)], at: TrackPosition(track: 0, offset: 0))
        #expect(engine.volume == 1)
        engine.setVolume(0.2, over: 1)
        #expect(await becomesTrue { engine.volume < 0.8 })
        #expect(engine.volume > 0.2)
        engine.play()
        #expect(engine.volume < 1)
        #expect(await becomesTrue { abs(engine.volume - 0.2) < 0.001 })
        engine.setVolume(0, over: 1)
        engine.pause()
        engine.setVolume(1, over: 0)
        #expect(engine.volume == 1)
        try await Task.sleep(for: .milliseconds(200))
        #expect(engine.volume == 1)
    }

    private func interruption(_ type: AVAudioSession.InterruptionType, _ options: AVAudioSession.InterruptionOptions = []) {
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), userInfo: [
            AVAudioSessionInterruptionTypeKey: type.rawValue, AVAudioSessionInterruptionOptionKey: options.rawValue,
        ])
    }

    @Test func aCallStopsTheBookAndItsEndMayBringItBack() async throws {
        let seen = events()
        engine.load([try audioFile(seconds: 20)], at: TrackPosition(track: 0, offset: 0))
        engine.play()
        interruption(.began)
        #expect(await becomesTrue { seen() == [.stopped] })
        #expect(engine.state == .paused)
        interruption(.ended, .shouldResume)
        #expect(await becomesTrue { seen() == [.stopped, .mayResume] })
    }

    @Test func aCallThatShouldNotResumeDoesNot() async throws {
        let seen = events()
        engine.load([try audioFile(seconds: 20)], at: TrackPosition(track: 0, offset: 0))
        engine.play()
        interruption(.began)
        interruption(.ended)
        interruption(.began)
        engine.pause()
        interruption(.ended, .shouldResume)
        try await Task.sleep(for: .milliseconds(200))
        #expect(seen() == [.stopped])
    }

    @Test func headphonesPulledOutPauseForGood() async throws {
        let seen = events()
        engine.load([try audioFile(seconds: 20)], at: TrackPosition(track: 0, offset: 0))
        engine.play()
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(), userInfo: [
            AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
        ])
        #expect(await becomesTrue { seen() == [.stopped] })
        interruption(.began)
        interruption(.ended, .shouldResume)
        try await Task.sleep(for: .milliseconds(200))
        #expect(seen() == [.stopped])
        #expect(engine.state == .paused)
    }

    /// The system's audio started anew: what was loaded is dead, and a book loaded after it plays.
    @Test func anAudioResetStopsTheBookAndTheNextOnePlays() async throws {
        let seen = events(), file = try audioFile(seconds: 20)
        engine.load([file], at: TrackPosition(track: 0, offset: 0))
        engine.setRate(1.5)
        engine.play()
        #expect(await becomesTrue { engine.position != nil })
        interruption(.began)
        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: AVAudioSession.sharedInstance())
        #expect(await becomesTrue { seen() == [.stopped, .reset] })
        #expect(engine.state == .paused && engine.position == nil && engine.isMuted)
        #expect(AVAudioSession.sharedInstance().category == .playback && AVAudioSession.sharedInstance().mode == .spokenAudio)
        interruption(.ended, .shouldResume)
        engine.load([file], at: TrackPosition(track: 0, offset: 5))
        engine.play()
        #expect(await becomesTrue { (engine.position?.offset ?? 0) > 5.5 })
        #expect(seen() == [.stopped, .reset])
        // The new player is watched as the old one was.
        interruption(.began)
        #expect(await becomesTrue { seen() == [.stopped, .reset, .stopped] })
    }

    /// The whole way: the book is paused where it was, and plays on from there.
    @Test func aBookGoesOnAfterAnAudioReset() async throws {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let track = AudioTrack(index: 1, duration: 20), name = "track-1.wav"
        try FileManager.default.createDirectory(at: store.folder(for: "b1"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: try audioFile(seconds: 20), to: store.fileURL(for: "b1", name: name))
        try store.save(DownloadedBook(id: "b1", title: "Silence", author: "", duration: 20, chapters: [], files: [.init(track: track, name: name)], downloadedAt: Date()))
        let client = ABSClient(server: person().server, keeper: TokenKeeper(store: InMemorySecretStore(person()), transport: NoSignal()), transport: NoSignal())
        let player = Player(api: OfflinePlayback(remote: client, local: client, store: store), engine: engine, device: DeviceInfo(deviceId: "test", clientVersion: "0", model: "Test"))
        await player.play("b1")
        #expect(await becomesTrue { (engine.position?.offset ?? 0) > 1 })
        await player.tick()
        let place = player.elapsed
        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: AVAudioSession.sharedInstance())
        #expect(await becomesTrue { !player.isPlaying && engine.position != nil })
        #expect(place > 0.9 && player.elapsed == place && engine.state == .paused && player.failure == nil)
        #expect(abs(try #require(engine.position).offset - place) < 0.1)
        await player.resume()
        #expect(await becomesTrue { (engine.position?.offset ?? 0) > place + 0.3 })
        await player.stop()
    }
}

private struct NoSignal: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResponse { throw URLError(.notConnectedToInternet) }
}

@MainActor
struct ArtworkTests {
    /// C1: MediaPlayer asks for the cover on its own queue, which used to end the app.
    @Test func theCoverCanBeAskedForOnAnyQueue() async {
        let size = CGSize(width: 40, height: 40)
        let cover = UIGraphicsImageRenderer(size: size).image { _ in }
        let artwork = NowPlayingBridge.artwork(cover)
        let isThere = await withCheckedContinuation { answer in
            nonisolated(unsafe) let artwork = artwork
            DispatchQueue.global().async { answer.resume(returning: artwork.image(at: size) != nil) }
        }
        #expect(isThere)
    }
}

struct DownloadAddressTests {
    @Test func aFileFromAnotherAddressIsRefused() throws {
        let asked = try #require(URL(string: "https://books.example.com/api/items/b1/file/1/download"))
        func came(from address: String) -> Bool { BackgroundDownloader.isSameServer(URL(string: address), as: asked) }
        #expect(came(from: "https://books.example.com/files/1.mp3"))
        #expect(came(from: "https://BOOKS.example.com:443/files/1.mp3"))
        #expect(!came(from: "https://www.example.com/api/items/b1/file/1/download"))
        #expect(!came(from: "http://books.example.com/api/items/b1/file/1/download"))
        #expect(!came(from: "https://books.example.com:8443/api/items/b1/file/1/download"))
        #expect(!BackgroundDownloader.isSameServer(nil, as: asked))
    }

    @Test func theTokenAFileWasAskedForWithCanBeReadBack() throws {
        var request = URLRequest(url: try #require(URL(string: "https://books.example.com/file")))
        #expect(BackgroundDownloader.token(of: request) == nil)
        request.setValue("Bearer access-1", forHTTPHeaderField: "Authorization")
        #expect(BackgroundDownloader.token(of: request) == "access-1")
    }
}

@MainActor
struct PlayerLayoutTests {
    /// The cover gives way to the controls, and never disappears.
    @Test func theCoverTakesTheRoomTheControlsLeave() {
        let folded = CGSize(width: 466, height: 530)
        #expect(PlayerColumn.cover(in: folded, beside: 380, largest: 800) == 142)
        #expect(PlayerColumn.cover(in: folded, beside: 900, largest: 800) == 96)
        #expect(PlayerColumn.cover(in: CGSize(width: 402, height: 900), beside: 400, largest: 800) == 370)
    }
}
