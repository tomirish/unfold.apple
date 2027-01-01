import AVFoundation
import Foundation
import Network
import Observation
#if canImport(UIKit)
import UIKit
#endif
import UnfoldKit

/// The signed-in world: the client, the library and the player, made once credentials exist.
@MainActor
@Observable
final class AppModel {
    /// One per app: the windows and the car share it.
    static let shared = AppModel()

    private(set) var client: ABSClient?
    private(set) var library: LibraryModel?
    private(set) var player: Player?
    #if os(macOS)
    /// What the AirPlay button sends elsewhere.
    private(set) var speaker: AVPlayer?
    /// Whether the mini player is there, in the place of the big window.
    @ObservationIgnored var isMiniOpen = false
    /// What the last big window showed, until the next one is opened.
    @ObservationIgnored var left: Navigation?
    #endif
    private(set) var finish: FinishModel?
    private(set) var upNext: UpNextModel?
    private(set) var ahead: AheadDownloads?
    /// Whether the server has everything heard here.
    private(set) var sync: SyncModel?
    /// The Library by series, author, narrator and list, and the search over all of it.
    private(set) var browse: BrowseModel?
    /// What to listen to while no book is in progress. Nil on the Apple TV, which doesn't show it.
    private(set) var discover: DiscoverModel?
    /// The listening record, for Stats and what was heard lately.
    private(set) var stats: StatsModel?
    private(set) var photo: ProfilePhoto?
    private(set) var credentials: Credentials?
    private(set) var serverVersion: String?
    private(set) var isStarting = true
    /// The device has not been unlocked since it was switched on, so the account can't be read yet.
    private(set) var isLocked = false
    /// The server refuses the saved sign-in. The book keeps playing; the rest needs a new sign-in.
    private(set) var signInNeeded = false
    /// Whether the sign-in screen is up over the library. Not Now closes it.
    var isAskingToSignIn = false
    /// Something asked for in the player that did not work, told over the tabs.
    var problem: String?
    /// The failure the listener was told of.
    private var seenFailure: PlayFailure?
    /// Signing out has begun: nothing of the account is shown outside the app from here on.
    private(set) var isSigningOut = false
    /// What says that CarPlay is connected: Unfold on the car's screen, or the sound going there.
    enum CarSign { case screen, sound }
    @ObservationIgnored var carSigns: Set<CarSign> = [] { didSet { player?.isInCar = !carSigns.isEmpty } }
    let signIn: SignInModel
    let downloadStore: DownloadStore
    let downloads: DownloadsModel
    /// Of this device, whoever is signed in.
    let playback: PlaybackSettings
    let appearance: AppearanceSettings
    /// How the text of ebooks looks.
    let ebooks: EbookSettings

    private let transport: any HTTPTransport
    private let keeper: TokenKeeper
    private let makeEngine: @MainActor () -> any AudioEngine
    private var bridge: NowPlayingBridge?
    private var ticker: Task<Void, Never>?
    private var offline: OfflinePlayback?
    private var starting: Task<Void, Never>?
    /// The network went, and soon the server counts as gone.
    private var losing: Task<Void, Never>?

    init(store: any SecretStore = KeychainSecretStore(), transport: any HTTPTransport = URLSessionTransport(),
         downloadStore: DownloadStore? = nil, playback: PlaybackSettings = PlaybackSettings(), appearance: AppearanceSettings = AppearanceSettings(),
         ebooks: EbookSettings = EbookSettings(),
         engine: @escaping @MainActor () -> any AudioEngine = { AVQueueAudioEngine() }) {
        #if os(iOS)
        // Before a sign-in gives this device its id.
        ListLayout.settle(in: .standard, hadUnfold: UserDefaults.standard.string(forKey: Self.deviceKey) != nil)
        #elseif os(macOS)
        KeptList.beginWithChapters(in: .standard)
        #endif
        self.transport = transport
        self.makeEngine = engine
        self.playback = playback
        self.appearance = appearance
        self.ebooks = ebooks
        let keeper = TokenKeeper(store: store, transport: transport)
        self.keeper = keeper
        self.signIn = SignInModel(transport: transport)
        let store = downloadStore ?? (try? DownloadStore.standard())
            ?? DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Downloads"))
        let downloader = BackgroundDownloader(store: store)
        store.clearOpened()
        self.downloadStore = store
        self.downloads = DownloadsModel(store: store, fetcher: downloader)
        downloader.model = downloads
        Task { [weak self] in
            for await _ in keeper.refusals { self?.signInWasRefused() }
        }
        Task { [weak self] in
            // The first is how things are now.
            for await path in NWPathMonitor().dropFirst() { await self?.networkChanged(isThere: path.status == .satisfied) }
        }
        #if os(iOS)
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.protectedDataDidBecomeAvailableNotification).map({ _ in }) {
                guard let self else { return }
                if isLocked { await start() }
            }
        }
        // The car's screen says nothing while Unfold is not on it.
        Task { [weak self] in
            let changes = NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification).map { _ in }
            self?.lookForCar()
            for await _ in changes { self?.lookForCar() }
        }
        #endif
    }

    #if os(iOS)
    private func lookForCar() {
        if AVAudioSession.sharedInstance().currentRoute.outputs.contains(where: { $0.portType == .carAudio }) {
            carSigns.insert(.sound)
        } else {
            carSigns.remove(.sound)
        }
    }
    #endif

    /// Opens the saved account. Every window and the car call this; it runs once, and they all wait
    /// for the same run, so a second window never replaces the player. While the device is locked
    /// there is nothing to open yet: unlocking it, or coming to the front, starts again.
    func start() async {
        let task = starting ?? Task {
            do {
                if let saved = try await keeper.saved() { open(saved) }
                isLocked = false
                isStarting = false
            } catch {
                isLocked = true
            }
        }
        starting = task
        await task.value
        if isLocked { starting = nil }
    }

    /// Unfold came to the front: try a refused sign-in again, and send listening done with no connection.
    func cameToFront() async {
        if isLocked { await start() }
        if signInNeeded, await keeper.tryAgain() {
            signInNeeded = false
            isAskingToSignIn = false
            await library?.load()
        }
        await sendOfflineListening()
        if let client { await downloads.resume(with: client, includingFailed: false) }
        await library?.catchUp()
        await keepUp()
    }

    /// What follows from the books and the places: Up Next, and what is downloaded for it.
    private func keepUp() async {
        await upNext?.refresh()
        ahead?.check()
    }

    /// The books on this device stand in for the library with no connection.
    private func followDownloads() {
        guard let browse, let library else { return }
        withObservationTracking {
            let books = downloads.downloaded.map(\.summary)
            browse.downloaded = books
            library.downloaded = books
        } onChange: { [weak self] in
            Task { @MainActor in self?.followDownloads() }
        }
    }

    /// A short gap, such as from Wi-Fi to cellular, is no loss: the network that is back ends the wait, and the question if it was asked.
    func networkChanged(isThere: Bool) async {
        losing?.cancel()
        losing = nil
        if isThere {
            await serverMayBeBack()
        } else {
            losing = Task {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { await serverMayBeGone() }
            }
        }
    }

    /// Asks the server, and with no answer only what is on the device is there to play. Without this it would be found out at the next load.
    func serverMayBeGone() async { await library?.load() }

    /// The connection is back, or listening got through again.
    func serverMayBeBack() async {
        bridge?.loadMissingArtwork()
        await sendOfflineListening()
        if library?.error != nil { await library?.load() }
        if let client { await downloads.resume(with: client, includingFailed: false) }
        ahead?.check()
    }

    /// Try Again in the sheet of the sync sign.
    func trySyncAgain() async {
        await sync?.tryAgain()
        if library?.error != nil { await library?.load() }
    }

    /// Sends listening done with no connection.
    func sendOfflineListening() async {
        await offline?.sendPending()
    }

    /// Keeps new credentials. The same person on the same server carries on where they were, book
    /// playing; anyone else starts afresh.
    func finishSignIn(_ new: Credentials) async {
        let isSamePerson = credentials?.account == new.account
        if client != nil, !isSamePerson { await signOut() }
        do {
            try await keeper.adopt(new)
        } catch {
            signIn.couldNotSave()
            return
        }
        signInNeeded = false
        isAskingToSignIn = false
        if isSamePerson {
            credentials = new
            await library?.load()
            await sendOfflineListening()
            if let client { await downloads.resume(with: client) }
        } else {
            open(new)
        }
    }

    /// The Keychain is emptied first. The last sync gets three seconds, then everything goes; the
    /// sign-out on the server carries on behind.
    func signOut() async {
        guard client != nil, !isSigningOut else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        ticker?.cancel()
        ahead?.stop()
        await keeper.leave()
        if let player { await Self.allow(.seconds(3), for: { await player.stop() }) }
        await keeper.signOut()
        await downloads.cancelAll()
        bridge?.clear()
        CoverStore.shared.empty()
        SleepSettings().forgetSleep()
        player?.history?.forgetAll()
        PDFPlaces(store: downloadStore).forgetAll()
        EbookPlaces(store: downloadStore).forgetAll()
        downloadStore.clearOpened()
        await photo?.remove()
        bridge = nil
        player = nil
        #if os(macOS)
        speaker = nil
        left = nil
        #endif
        finish = nil
        upNext = nil
        ahead = nil
        sync = nil
        browse = nil
        discover = nil
        stats = nil
        photo = nil
        problem = nil
        offline = nil
        library = nil
        client = nil
        credentials = nil
        serverVersion = nil
        signInNeeded = false
        isAskingToSignIn = false
    }

    /// Why the book asked for last did not play, with its name where the screen is about another one.
    func failure(on bookID: String?) -> String? {
        guard let failed = player?.failed else { return nil }
        return failed.bookID == bookID ? failed.reason : failed.told(of: title(of: failed.bookID))
    }

    /// The same for a book that is not the one in the player, until it was read.
    var playProblem: String? {
        guard let player, let failed = player.failed, failed != seenFailure, failed.bookID != player.session?.libraryItemId else { return nil }
        return failure(on: player.session?.libraryItemId)
    }

    func forgetPlayProblem() { seenFailure = player?.failed }

    /// What a mark needs to know of a book shown anywhere.
    func book(toMark id: String) -> MarkedBook {
        if let book = library?.books.first(where: { $0.id == id }) ?? downloads.downloaded.first(where: { $0.id == id })?.summary {
            return MarkedBook(id: id, title: book.title, author: book.author, duration: book.duration)
        }
        let next = upNext?.books.first { $0.id == id }
        return MarkedBook(id: id, title: next?.title ?? "", author: next?.author ?? "", duration: next?.duration ?? 0)
    }

    func title(of bookID: String) -> String? {
        library?.books.first { $0.id == bookID }?.title ?? downloads.downloaded.first { $0.id == bookID }?.title
            ?? upNext?.books.first { $0.id == bookID }?.title
    }

    /// A link with a server's address was opened. It changes nothing for anyone signed in.
    func prefillSignIn(_ address: String) {
        guard client == nil, !isStarting else { return }
        signIn.prefill(address)
    }

    private func signInWasRefused() {
        guard let credentials, !signInNeeded, !isSigningOut else { return }
        signIn.fill(from: credentials)
        signInNeeded = true
        isAskingToSignIn = true
    }

    private func open(_ saved: Credentials) {
        let client = ABSClient(server: saved.server, keeper: keeper, transport: transport, userID: saved.userID)
        downloadStore.claim(for: saved.userID)
        downloads.reload()
        let offline = OfflinePlayback(remote: client, local: client, store: downloadStore)
        #if os(iOS)
        let shake: (any ShakeSensor)? = MotionShakeSensor()
        #else
        let shake: (any ShakeSensor)? = nil
        #endif
        let engine = makeEngine()
        #if os(macOS)
        speaker = (engine as? AVQueueAudioEngine)?.speaker
        #endif
        let player = Player(api: offline, engine: engine, device: Self.device(), settings: playback, shake: shake)
        player.history = PlaybackHistory(store: downloadStore)
        let library = LibraryModel(api: client)
        let places = downloadStore
        library.onProgress = {
            places.noteServerPlaces($0, for: saved.userID)
            Task { await offline.heardFromServer() }
        }
        library.placeHere = { places.place(of: $0) }
        let upNext = UpNextModel(client: client, library: library, store: downloadStore)
        let ahead = AheadDownloads(upNext: upNext, library: library, downloads: downloads, store: downloadStore, client: client)
        let browse = BrowseModel(client: client, library: library)
        #if os(tvOS)
        // An Apple TV has no screen for downloads and clears its files as it likes.
        ahead.ahead = .off
        #endif
        player.background = BackgroundTask()
        player.isInCar = !carSigns.isEmpty
        player.playOn(with: upNext, downloads: ahead, library: library)
        library.onLoad = { [weak self, weak browse] in
            Task { await self?.keepUp() }
            Task { await browse?.load() }
        }
        let sync = SyncModel(playback: offline)
        let gotThrough = { [weak self, weak library] in
            if library?.error != nil { Task { await self?.serverMayBeBack() } }
        }
        player.onSent = gotThrough
        sync.onSent = gotThrough
        self.offline = offline
        self.sync = sync
        self.client = client
        self.credentials = saved
        self.library = library
        self.player = player
        let finish = FinishModel(player: player, playback: offline)
        ahead.undoable = { [weak finish] in finish?.marked?.bookID }
        self.finish = finish
        self.upNext = upNext
        self.ahead = ahead
        self.browse = browse
        #if !os(tvOS)
        discover = DiscoverModel(library: library, browse: browse, upNext: upNext)
        #endif
        self.stats = StatsModel(api: client)
        let photo = ProfilePhoto(account: saved.account, store: downloadStore)
        self.photo = photo
        followDownloads()
        self.bridge = NowPlayingBridge(player: player, client: client, store: downloadStore)
        startTicker()
        let transport = self.transport
        Task {
            let version = try? await ABSClient.status(of: saved.server, transport: transport).serverVersion
            if credentials?.account == saved.account { serverVersion = version }
        }
        Task { await photo.load() }
        Task { await offline.sendPending() }
        Task { await downloads.resume(with: client) }
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                await self.player?.tick()
                self.bridge?.refresh()
                // With the sign-in refused nothing gets through, and signing in again sends it.
                if !self.signInNeeded { self.sync?.tick() }
            }
        }
    }

    /// Waits for `work`, but no longer than `limit`. Work that takes longer carries on behind.
    private static func allow(_ limit: Duration, for work: @escaping @MainActor () async -> Void) async {
        let (finished, signal) = AsyncStream.makeStream(of: Void.self)
        Task {
            await work()
            signal.finish()
        }
        let clock = Task {
            try? await Task.sleep(for: limit)
            signal.finish()
        }
        for await _ in finished {}
        clock.cancel()
    }

    private static let deviceKey = "deviceID"

    /// A random id per install, so the server can tell this phone's sessions apart. Nothing else.
    private static func device() -> DeviceInfo {
        let id = UserDefaults.standard.string(forKey: deviceKey) ?? {
            let new = UUID().uuidString
            UserDefaults.standard.set(new, forKey: deviceKey)
            return new
        }()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        #if os(iOS) || os(tvOS)
        let model = UIDevice.current.model
        #else
        let model = "Mac"
        #endif
        return DeviceInfo(deviceId: id, clientVersion: version, model: model)
    }
}
