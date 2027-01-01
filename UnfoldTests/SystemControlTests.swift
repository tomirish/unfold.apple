import Foundation
import MediaPlayer
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// What the Lock Screen, Control Center and the car are told. The information is the whole app's, and
/// other tests write it too: nothing here waits between writing and reading.
@MainActor
@Suite(.serialized)
struct SystemControlTests {
    private let server = SmallServer()

    private func playing() async throws -> (AppModel, Player, SilentEngine, NowPlayingBridge) {
        final class Made { var engine: SilentEngine? }
        let made = Made()
        BookSpeeds().set(1, for: "b1")
        let settings = PlaybackSettings(defaults: UserDefaults(suiteName: "unfold-controls-\(UUID().uuidString)")!)
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: store, playback: settings) {
            let engine = SilentEngine()
            made.engine = engine
            return engine
        }
        await app.start()
        let player = try #require(app.player), client = try #require(app.client)
        await player.play("b1")
        return (app, player, try #require(made.engine), NowPlayingBridge(player: player, client: client, store: store))
    }

    /// Without the app, whose own Lock Screen asks for covers too.
    private func playingAlone() async -> (Player, DownloadStore, NowPlayingBridge) {
        CoverStore.shared.empty()
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let client = ABSClient(server: person().server, keeper: TokenKeeper(store: InMemorySecretStore(person()), transport: server), transport: server)
        let player = Player(api: OfflinePlayback(remote: client, local: client, store: store), engine: SilentEngine(),
                            device: DeviceInfo(deviceId: "test", clientVersion: "0", model: "Test"))
        await player.play("b1")
        return (player, store, NowPlayingBridge(player: player, client: client, store: store))
    }

    private static func cover(_ side: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).jpegData(withCompressionQuality: 0.8) {
            UIColor.orange.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private var info: [String: Any]? {
        get { MPNowPlayingInfoCenter.default().nowPlayingInfo }
        nonmutating set { MPNowPlayingInfoCenter.default().nowPlayingInfo = newValue }
    }

    @Test func theTwoLinesAndTheBar() async throws {
        let (_, player, _, bridge) = try await playing()
        bridge.refresh()
        #expect(info?[MPMediaItemPropertyTitle] as? String == "Three Parts")
        #expect(info?[MPMediaItemPropertyArtist] as? String == hard("13% · 8 h 37 min left"))
        #expect(info?[MPMediaItemPropertyPlaybackDuration] as? Double == 36_000)
        #expect(info?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == player.elapsed)
        // No news: what is there stays, whatever it is.
        info = [MPMediaItemPropertyTitle: "Not written again"]
        bridge.refresh()
        #expect(info?[MPMediaItemPropertyTitle] as? String == "Not written again")
        player.skipForward()
        bridge.refresh()
        #expect(info?[MPMediaItemPropertyTitle] as? String == "Three Parts")
        await player.stop()
        bridge.refresh()
        #expect(info == nil)
    }

    /// In a car or a plane the picture was missing from the Lock Screen for as long as the book played.
    @Test func aDownloadedBookHasItsCoverWithNoSignal() async throws {
        let (player, store, bridge) = await playingAlone()
        server.loseSignal()
        try FileManager.default.createDirectory(at: store.folder(for: "b1"), withIntermediateDirectories: true)
        try Self.cover(300).write(to: store.coverURL(for: "b1"))
        bridge.refresh()
        #expect(try await becomes { bridge.artwork != nil })
        #expect(bridge.artwork?.bounds.width == 300 && server.count("/cover") == 0)
        await player.stop()
    }

    /// It is asked for at the next Play and when the connection is back, and not in between.
    @Test func aCoverThatDidNotComeIsAskedForAgain() async throws {
        let (player, _, bridge) = await playingAlone()
        bridge.refresh()
        #expect(try await becomes { server.count("/cover") == 1 })
        try await Task.sleep(for: .milliseconds(200))
        for _ in 0..<5 {
            player.skipForward()
            bridge.refresh()
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(server.count("/cover") == 1 && bridge.artwork == nil)
        await player.pause()
        bridge.refresh()
        await player.resume()
        bridge.refresh()
        #expect(try await becomes { server.count("/cover") == 2 })
        try await Task.sleep(for: .milliseconds(200))
        server.cover = Self.cover(600)
        bridge.loadMissingArtwork()
        #expect(try await becomes { bridge.artwork != nil })
        bridge.loadMissingArtwork()
        try await Task.sleep(for: .milliseconds(200))
        #expect(server.count("/cover") == 3)
        await player.stop()
    }

    @Test func theSettingsReachTheSystemsButtons() async throws {
        let (app, player, _, bridge) = try await playing()
        let center = MPRemoteCommandCenter.shared()
        app.playback.skipBack = 10
        app.playback.skipForward = 45
        app.playback.isBarLocked = true
        bridge.refresh()
        #expect(center.skipBackwardCommand.preferredIntervals == [10] && center.skipForwardCommand.preferredIntervals == [45])
        #expect(!center.changePlaybackPositionCommand.isEnabled)
        app.playback.isBarLocked = false
        bridge.refresh()
        #expect(center.changePlaybackPositionCommand.isEnabled)
        await player.stop()
    }
}
