import Foundation
import MediaPlayer
import Testing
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
        return (app, player, try #require(made.engine), NowPlayingBridge(player: player, client: client))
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
