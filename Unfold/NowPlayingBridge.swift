import MediaPlayer
import UIKit
import UnfoldKit

/// The lock screen, Control Center and headphone controls, kept in step with the player.
@MainActor
final class NowPlayingBridge {
    private let player: Player
    private let client: ABSClient
    private var artwork: MPMediaItemArtwork?
    private var artworkFor: String?

    init(player: Player, client: ABSClient) {
        self.player = player
        self.client = client
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.player.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in await self?.player.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in await self?.player.toggle() }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.player.skip(by: -15) }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [30]
        center.skipForwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.player.skip(by: 30) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let change = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = change.positionTime
            MainActor.assumeIsolated { self?.player.seek(to: time) }
            return .success
        }
    }

    /// Called once a second by the app.
    func refresh() {
        guard let session = player.session else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        if artworkFor != session.libraryItemId { loadArtwork(for: session.libraryItemId) }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: session.displayTitle ?? "",
            MPMediaItemPropertyArtist: session.displayAuthor ?? "",
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(for id: String) {
        artworkFor = id
        artwork = nil
        let client = self.client
        Task { [weak self] in
            guard let data = try? await client.cover(of: id, width: 600), let image = UIImage(data: data) else { return }
            self?.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
    }
}
