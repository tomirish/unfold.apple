import Foundation
import Observation
import UIKit
import UnfoldKit

/// The signed-in world: the client, the library and the player, made once credentials exist.
@MainActor
@Observable
final class AppModel {
    private(set) var client: ABSClient?
    private(set) var library: LibraryModel?
    private(set) var player: Player?
    private(set) var credentials: Credentials?
    private(set) var serverVersion: String?
    private(set) var isStarting = true
    let signIn: SignInModel

    private let transport: any HTTPTransport
    private let keeper: TokenKeeper
    private var bridge: NowPlayingBridge?
    private var ticker: Task<Void, Never>?

    init(store: any SecretStore = KeychainSecretStore(), transport: any HTTPTransport = URLSessionTransport()) {
        self.transport = transport
        self.keeper = TokenKeeper(store: store, transport: transport)
        self.signIn = SignInModel(transport: transport)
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
        library = nil
        client = nil
        credentials = nil
        serverVersion = nil
    }

    private func open(_ saved: Credentials) {
        let client = ABSClient(server: saved.server, keeper: keeper, transport: transport)
        let player = Player(api: client, engine: AVQueueAudioEngine(), device: Self.device())
        self.client = client
        self.credentials = saved
        self.library = LibraryModel(api: client)
        self.player = player
        self.bridge = NowPlayingBridge(player: player, client: client)
        startTicker()
        let transport = self.transport
        Task { serverVersion = try? await ABSClient.status(of: saved.server, transport: transport).serverVersion }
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
        return DeviceInfo(deviceId: id, clientVersion: version, model: UIDevice.current.model)
    }
}
