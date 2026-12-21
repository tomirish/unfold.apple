import Foundation
import Observation

/// What the audio engine reports back.
public enum AudioEngineEvent: Equatable, Sendable {
    case trackEnded(Int)
    case failed(Int?)
}

/// The seam between the player's rules and AVFoundation. Tests use a fake.
@MainActor
public protocol AudioEngine: AnyObject {
    func load(_ tracks: [URL], at position: TrackPosition)
    func play()
    func pause()
    func seek(to position: TrackPosition)
    var position: TrackPosition { get }
    var onEvent: ((AudioEngineEvent) -> Void)? { get set }
}

/// The server side of listening: open a session, report progress, close it.
public protocol PlaybackAPI: Sendable {
    func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession
    func sync(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws
    func close(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws
    func trackURL(session: PlaybackSession, track: AudioTrack) -> URL
}

extension ABSClient: PlaybackAPI {
    public func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession {
        let data = try await post("api/items/\(bookID)/play", json: PlayRequest(deviceInfo: device))
        return try JSONDecoder().decode(PlaybackSession.self, from: data)
    }

    public func sync(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        _ = try await post("api/session/\(session.id)/sync",
                           json: SyncBody(currentTime: currentTime, timeListened: timeListened, duration: session.duration))
    }

    public func close(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        _ = try await post("api/session/\(session.id)/close",
                           json: SyncBody(currentTime: currentTime, timeListened: timeListened, duration: session.duration))
    }

    /// The public session route: it carries no token, so none ends up in a URL, a log or AirPlay.
    public func trackURL(session: PlaybackSession, track: AudioTrack) -> URL {
        server.endpoint("public/session/\(session.id)/track/\(track.index)")
    }
}

/// Listening: one book at a time, its place kept on the server.
///
/// The app calls `tick(_:)` once a second while it runs. Time listened counts time played, not
/// distance moved, so a skip adds nothing. Progress goes to the server every `syncEvery` seconds
/// of listening and at once on pause; a failed sync carries its time into the next, which waits
/// another `syncEvery` rather than retrying every second.
@MainActor
@Observable
public final class Player {
    public private(set) var session: PlaybackSession?
    public private(set) var isPlaying = false
    public private(set) var elapsed: Double = 0
    public private(set) var failure: String?

    public var duration: Double { timeline.duration }

    private let api: any PlaybackAPI
    private let engine: any AudioEngine
    private let device: DeviceInfo
    private let syncEvery: Double
    private var timeline = BookTimeline(tracks: [])
    private var unsynced: Double = 0
    private var sinceAttempt: Double = 0
    private var reopened = false

    public init(api: any PlaybackAPI, engine: any AudioEngine, device: DeviceInfo, syncEvery: Double = 15) {
        self.api = api
        self.engine = engine
        self.device = device
        self.syncEvery = syncEvery
        engine.onEvent = { [weak self] event in
            guard let self else { return }
            Task { await self.handle(event) }
        }
    }

    /// Plays a book from where its session says, closing any other book first.
    public func play(_ bookID: String) async {
        if session?.libraryItemId == bookID {
            resume()
            return
        }
        await stop()
        failure = nil
        reopened = false
        do {
            let opened = try await api.openSession(for: bookID, device: device)
            start(opened, at: opened.currentTime)
        } catch {
            failure = "Couldn't play this book."
        }
    }

    public func resume() {
        guard session != nil else { return }
        engine.play()
        isPlaying = true
    }

    public func pause() async {
        guard session != nil else { return }
        engine.pause()
        isPlaying = false
        elapsed = timeline.bookTime(of: engine.position)
        await syncNow()
    }

    public func toggle() async {
        if isPlaying { await pause() } else { resume() }
    }

    public func skip(by seconds: Double) {
        seek(to: elapsed + seconds)
    }

    public func seek(to bookTime: Double) {
        guard session != nil else { return }
        let target = min(max(0, bookTime), timeline.duration)
        engine.seek(to: timeline.locate(target))
        elapsed = target
    }

    /// Closes the session with whatever listening has not been sent yet.
    public func stop() async {
        guard let open = session else { return }
        engine.pause()
        isPlaying = false
        let time = elapsed, listened = unsynced
        session = nil
        unsynced = 0
        try? await api.close(open, currentTime: time, timeListened: listened)
    }

    /// One second (or `seconds`) of wall time has passed.
    public func tick(_ seconds: Double = 1) async {
        guard isPlaying, session != nil else { return }
        unsynced += seconds
        sinceAttempt += seconds
        elapsed = timeline.bookTime(of: engine.position)
        if sinceAttempt >= syncEvery { await syncNow() }
    }

    public func handle(_ event: AudioEngineEvent) async {
        guard let open = session else { return }
        switch event {
        case .trackEnded(let index):
            if index >= timeline.tracks.count - 1 {
                isPlaying = false
                elapsed = timeline.duration
                session = nil
                let listened = unsynced
                unsynced = 0
                try? await api.close(open, currentTime: elapsed, timeListened: listened)
            } else {
                elapsed = timeline.bookTime(of: TrackPosition(track: index + 1, offset: 0))
            }
        case .failed:
            guard !reopened else {
                engine.pause()
                isPlaying = false
                failure = "Couldn't play this book."
                return
            }
            reopened = true
            let place = elapsed
            do {
                let fresh = try await api.openSession(for: open.libraryItemId, device: device)
                start(fresh, at: place)
            } catch {
                isPlaying = false
                failure = "Couldn't play this book."
            }
        }
    }

    private func start(_ opened: PlaybackSession, at time: Double) {
        session = opened
        sinceAttempt = 0
        timeline = BookTimeline(tracks: opened.audioTracks)
        elapsed = min(max(0, time), timeline.duration)
        let urls = opened.audioTracks.map { api.trackURL(session: opened, track: $0) }
        engine.load(urls, at: timeline.locate(elapsed))
        engine.play()
        isPlaying = true
    }

    private func syncNow() async {
        guard let open = session else { return }
        let listened = unsynced
        sinceAttempt = 0
        do {
            try await api.sync(open, currentTime: elapsed, timeListened: listened)
            unsynced -= listened
        } catch {
            // Keep the time: the next sync carries it.
        }
    }
}
