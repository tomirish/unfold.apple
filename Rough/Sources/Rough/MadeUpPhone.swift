import Foundation
import Observation

/// Stands in for AVFoundation: loads, buffers a stream as fast as the weather lets it, runs dry,
/// fails, and is interrupted. `step` moves it on.
@MainActor
final class MadeUpEngine: AudioEngine {
    var onEvent: ((AudioEngineEvent) -> Void)?
    private let server: MadeUpServer
    private let time = VirtualTime.shared
    private var dice: Dice
    private var files: [URL] = []
    private var place = TrackPosition(track: 0, offset: 0)
    private var rate = 1.0
    private var wantsSound = false
    private var isInterrupted = false
    private var hasFailed = false
    private var hasEnded = false
    /// Seconds of audio here and ready.
    private var buffer = 0.0
    private var dryFor = 0.0
    private(set) var loads = 0

    init(server: MadeUpServer, seed: Int) {
        self.server = server
        dice = Dice(seed &+ 31)
    }

    func load(_ tracks: [URL], at position: TrackPosition) {
        pause()
        files = tracks
        loads += 1
        begin(at: position)
    }
    private func begin(at position: TrackPosition) {
        place = position
        hasFailed = false
        hasEnded = false
        hasLoaded = false
        buffer = 0
        dryFor = 0
        hadSound = false
    }
    func play() { wantsSound = true; isInterrupted = false }
    func pause() { wantsSound = false; isInterrupted = false }
    func seek(to position: TrackPosition) { begin(at: position) }
    func setRate(_ rate: Double) { self.rate = rate }
    func setVoiceBoost(_ isOn: Bool) {}
    private(set) var volume = 1.0
    func setVolume(_ volume: Double, over seconds: Double) { self.volume = volume }
    var position: TrackPosition? { hasFailed || !hasLoaded ? nil : place }
    var state: AudioEngineState { !wantsSound ? .paused : isSounding ? .playing : .waiting }
    /// Audio of this file has arrived. Running dry later does not take the place away.
    private var hasLoaded = false
    /// There was sound in the last step, and nothing has stopped it since.
    var isSounding: Bool { wantsSound && hadSound }
    private var hadSound = false

    /// A call comes in, or headphones are pulled out. True when that stopped the sound.
    func interrupt(forGood: Bool) -> Bool {
        guard wantsSound else { return false }
        wantsSound = false
        isInterrupted = !forGood
        onEvent?(.stopped)
        return true
    }
    /// The call is over. True when the book is asked to go on.
    func interruptionEnds() -> Bool {
        guard isInterrupted else { return false }
        isInterrupted = false
        onEvent?(.mayResume)
        return true
    }
    func breaks() {
        guard !files.isEmpty, !hasFailed, !hasEnded else { return }
        hasFailed = true
        onEvent?(.failed(place.track))
    }

    func step(_ seconds: Double) {
        hadSound = false
        guard files.indices.contains(place.track), !hasFailed, !hasEnded else { return }
        let file = files[place.track]
        if file.isFileURL {
            buffer = 1000
        } else if server.isOpen(file.pathComponents[3]) {
            buffer = min(120, buffer + server.streamSpeed * seconds)
        } else if buffer <= rate * seconds {
            // The server has forgotten the session: 404.
            breaks()
            return
        }
        if buffer > 0 { hasLoaded = true }
        guard wantsSound else { return }
        guard buffer > 0 else {
            dryFor += seconds
            if dryFor > 20, dice.chance(5) { breaks() }
            return
        }
        dryFor = 0
        hadSound = true
        let step = min(rate * seconds, buffer)
        buffer -= step
        place.offset += step
        let length = server.length(of: file)
        guard place.offset >= length else { return }
        let ended = place.track
        if ended + 1 < files.count { place = TrackPosition(track: ended + 1, offset: 0) } else { hasEnded = true }
        onEvent?(.trackEnded(ended))
    }
}

/// Feels a shake only while it is on, as the phone's own does.
@MainActor
final class MadeUpShake: ShakeSensor {
    var onShake: (() -> Void)?
    private(set) var isOn = false
    func start() { isOn = true }
    func stop() { isOn = false }
    func shake() { if isOn { onShake?() } }
}

extension MadeUpServer {
    /// How long the file at an address plays: a stream's, or a download's.
    func length(of file: URL) -> Double {
        let parts = file.pathComponents
        if file.isFileURL {
            let number = Int(file.deletingPathExtension().lastPathComponent.split(separator: "-").last ?? "1") ?? 1
            return book(parts[parts.count - 2]).tracks[number - 1]
        }
        return book(bookOfSession[parts[3]]!).tracks[Int(parts[5])! - 1]
    }
}

/// The app's way out. A closed app's calls are never answered.
final class Line: HTTPTransport, @unchecked Sendable {
    let server: MadeUpServer
    var isCut = false
    init(_ server: MadeUpServer) { self.server = server }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        if isCut { try await forever() }
        let answer = try await server.send(request)
        if isCut { try await forever() }
        return answer
    }
    private func forever() async throws { try await VirtualTime.shared.sleep(1e12) }
}

/// Downloads that the system drops when Unfold is closed.
final class MadeUpFetcher: FileFetcher, @unchecked Sendable {
    private let line: Line
    private let store: DownloadStore
    @MainActor weak var model: DownloadsModel?
    private var coming: [DownloadFile: Task<Void, Never>] = [:]
    private var dice = Dice(5)

    init(line: Line, store: DownloadStore) {
        self.line = line
        self.store = store
    }

    func start(_ jobs: [DownloadJob], token: String) async {
        for job in jobs {
            let file = DownloadFile(bookID: job.bookID, fileName: job.fileName)
            guard coming[file] == nil else { continue }
            let wait = dice.between(1, 60)
            coming[file] = Task { @MainActor in
                do { try await VirtualTime.shared.sleep(wait) } catch { return }
                coming[file] = nil
                if line.isCut { return }
                switch line.server.weather {
                case .gone: await model?.fileFailed(bookID: job.bookID, fileName: job.fileName, problem: .stopped)
                case .broken: await model?.fileFailed(bookID: job.bookID, fileName: job.fileName, problem: .server(502))
                case _ where !line.server.takes(token):
                    await model?.fileFailed(bookID: job.bookID, fileName: job.fileName, problem: .oldToken(token))
                default:
                    try? Data("audio".utf8).write(to: store.fileURL(for: job.bookID, name: job.fileName))
                    model?.fileFinished(bookID: job.bookID, fileName: job.fileName)
                }
            }
        }
    }
    func cancel(bookID: String) async {
        for (file, task) in coming where file.bookID == bookID {
            task.cancel()
            coming[file] = nil
        }
    }
    func underway() async -> Set<DownloadFile> { Set(coming.keys) }
    func setPaused(_ isPaused: Bool, bookID: String) async {}
    func setFirst(_ bookID: String?) async {}
    var isBusy: Bool { !coming.isEmpty }
}

/// A locked phone all the time: 28 seconds without sound, and no more.
@MainActor
final class ShortTime: BackgroundTime {
    private var clock: Task<Void, Never>?
    func begin(_ ranOut: @escaping @MainActor () -> Void) {
        end()
        clock = Task {
            do { try await VirtualTime.shared.sleep(28) } catch { return }
            ranOut()
        }
    }
    func end() {
        clock?.cancel()
        clock = nil
    }
}

/// Unfold, open: what AppModel makes of UnfoldKit, with the made-up engine and server.
@MainActor
final class App {
    let server: MadeUpServer
    let line: Line
    let keeper: TokenKeeper
    let client: ABSClient
    let offline: OfflinePlayback
    let engine: MadeUpEngine
    let shake = MadeUpShake()
    let player: Player
    let feed: NowPlayingFeed
    let finish: FinishModel
    let library: LibraryModel
    let downloads: DownloadsModel
    let upNext: UpNextModel
    let ahead: AheadDownloads
    private let fetcher: MadeUpFetcher
    var isDownloading: Bool { fetcher.isBusy }
    /// Told when a book has ended, with the one that plays next.
    var onEnd: ((String?) -> Void)?
    private(set) var isOpen = true
    private(set) var signInNeeded = false
    /// How often something a screen reads has changed.
    private(set) var redraws: [String: Int] = [:]
    /// Told once a second, after the player's own tick.
    var onSecond: (() -> Void)?

    init(server: MadeUpServer, store: DownloadStore, secrets: InMemorySecretStore, defaults: UserDefaults, seed: Int) {
        let time = VirtualTime.shared
        self.server = server
        line = Line(server)
        keeper = TokenKeeper(store: secrets, transport: line)
        client = ABSClient(server: try! ServerAddress(parsing: "books.example.com"), keeper: keeper, transport: line, userID: "u1")
        store.claim(for: "u1")
        offline = OfflinePlayback(remote: client, local: client, store: store, now: { time.date })
        engine = MadeUpEngine(server: server, seed: seed)
        player = Player(api: offline, engine: engine, device: DeviceInfo(deviceId: "phone", clientVersion: "0.1.0", model: "iPhone"),
                        speeds: BookSpeeds(defaults: defaults), boosts: BookBoosts(defaults: defaults), settings: PlaybackSettings(defaults: defaults),
                        sleepSettings: SleepSettings(defaults: defaults), shake: shake, uptime: { time.seconds }, now: { time.date })
        feed = NowPlayingFeed(player: player, uptime: { time.seconds })
        player.history = PlaybackHistory(folder: store.historyFolder, now: { time.date })
        finish = FinishModel(player: player, playback: offline)
        library = LibraryModel(api: client, defaults: defaults)
        fetcher = MadeUpFetcher(line: line, store: store)
        downloads = DownloadsModel(store: store, fetcher: fetcher)
        fetcher.model = downloads
        library.onProgress = { store.noteServerPlaces($0, for: "u1") }
        library.placeHere = { store.place(of: $0) }
        upNext = UpNextModel(api: client, library: library, store: store, defaults: defaults, now: { time.date })
        ahead = AheadDownloads(upNext: upNext, library: library, downloads: downloads, store: store, client: client,
                               defaults: defaults, room: { 1_000_000_000_000 })
        player.background = ShortTime()
        player.playOn(with: upNext, downloads: ahead, library: library)
        let ask = player.nextBook
        player.nextBook = { [weak self] sleep in
            let next = ask?(sleep)
            self?.onEnd?(next)
            return next
        }
        Task { [weak self, keeper] in
            for await _ in keeper.refusals { self?.signInNeeded = true }
        }
        Task { [upNext, ahead] in
            await library.load()
            await upNext.refresh()
            ahead.check()
        }
        Task { await offline.sendPending() }
        Task { await downloads.resume(with: client) }
        Task { [weak self] in
            while let self, self.isOpen {
                self.engine.step(1)
                self.watch()
                try? await Task.sleep(for: .seconds(1))
                guard self.isOpen else { return }
                await self.player.tick()
                if self.feed.update() != .same { self.redraws["Lock Screen", default: 0] += 1 }
                self.onSecond?()
            }
        }
    }

    /// Closed by the system, with no goodbye.
    func close() {
        isOpen = false
        line.isCut = true
        engine.pause()
        engine.onEvent = nil
        onSecond = nil
        onEnd = nil
        ahead.stop()
    }

    func cameToFront() async {
        await offline.sendPending()
        await downloads.resume(with: client, includingFailed: false)
        await library.catchUp()
        await upNext.refresh()
        ahead.check()
    }

    func serverMayBeBack() async {
        await offline.sendPending()
        if library.error != nil { await library.load() }
    }

    func signInAgain() async {
        try? await keeper.adopt(server.signIn())
        signInNeeded = false
        await library.load()
        await offline.sendPending()
    }

    /// What Now Playing and the library read. One watch at a time for each, as SwiftUI keeps them.
    private var watched: Set<String> = []
    private func watch() {
        watch("place") { _ = $0.player.elapsed }
        watch("player") { _ = ($0.player.session, $0.player.isPlaying, $0.player.isWaiting, $0.player.failure, $0.player.speed, $0.player.finished) }
        watch("sleep timer") { _ = $0.player.sleep }
        watch("saved on this device") { _ = $0.player.isPlaceOnDeviceOnly }
        watch("moved from") { _ = $0.player.movedFrom }
        watch("library") { _ = ($0.library.books.count, $0.library.progress.count, $0.library.continueListening.count, $0.library.error) }
        watch("up next") { _ = ($0.upNext.books.count, $0.upNext.problem, $0.ahead.waiting.count, $0.ahead.needsRoom) }
    }

    private func watch(_ what: String, _ read: (App) -> Void) {
        guard watched.insert(what).inserted else { return }
        withObservationTracking { read(self) } onChange: { [weak self] in
            MainActor.assumeIsolated {
                self?.watched.remove(what)
                self?.redraws[what, default: 0] += 1
            }
        }
    }
}
