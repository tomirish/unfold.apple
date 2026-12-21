import Foundation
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
    private(set) var credentials: Credentials?
    private(set) var serverVersion: String?
    private(set) var isStarting = true
    let signIn: SignInModel
    let downloadStore: DownloadStore
    let downloads: DownloadsModel

    private let transport: any HTTPTransport
    private let keeper: TokenKeeper
    private var bridge: NowPlayingBridge?
    private var ticker: Task<Void, Never>?
    private var offline: OfflinePlayback?

    init(store: any SecretStore = KeychainSecretStore(), transport: any HTTPTransport = URLSessionTransport()) {
        self.transport = transport
        self.keeper = TokenKeeper(store: store, transport: transport)
        self.signIn = SignInModel(transport: transport)
        let store = (try? DownloadStore.standard())
            ?? DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Downloads"))
        let downloader = BackgroundDownloader(store: store)
        self.downloadStore = store
        self.downloads = DownloadsModel(store: store, fetcher: downloader)
        downloader.model = downloads
    }

    /// Sends listening done with no connection. Called when Unfold comes to the front.
    func sendOfflineListening() async {
        await offline?.sendPending()
    }

    func start() async {
        if let saved = await keeper.current { open(saved) }
        isStarting = false
    }

    func finishSignIn(_ new: Credentials) async {
        do {
            try await keeper.adopt(new)
            open(new)
        } catch {
            // The Keychain refused: stay signed out rather than hold tokens nowhere.
        }
    }

    func signOut() async {
        ticker?.cancel()
        await player?.stop()
        await keeper.signOut()
        bridge = nil
        player = nil
        offline = nil
        library = nil
        client = nil
        credentials = nil
        serverVersion = nil
    }

    private func open(_ saved: Credentials) {
        let client = ABSClient(server: saved.server, keeper: keeper, transport: transport)
        downloadStore.claim(for: "\(saved.server.host)|\(saved.userID)")
        downloads.reload()
        let offline = OfflinePlayback(remote: client, local: client, store: downloadStore)
        let player = Player(api: offline, engine: AVQueueAudioEngine(), device: Self.device())
        self.offline = offline
        self.client = client
        self.credentials = saved
        self.library = LibraryModel(api: client)
        self.player = player
        self.bridge = NowPlayingBridge(player: player, client: client)
        startTicker()
        let transport = self.transport
        Task { serverVersion = try? await ABSClient.status(of: saved.server, transport: transport).serverVersion }
        Task { await offline.sendPending() }
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                await self.player?.tick(1)
                self.bridge?.refresh()
            }
        }
    }

    /// A random id per install, so the server can tell this phone's sessions apart. Nothing else.
    private static func device() -> DeviceInfo {
        let key = "deviceID"
        let id = UserDefaults.standard.string(forKey: key) ?? {
            let new = UUID().uuidString
            UserDefaults.standard.set(new, forKey: key)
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
