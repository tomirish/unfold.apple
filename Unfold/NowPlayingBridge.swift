import MediaPlayer
import SwiftUI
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
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.preferredIntervals = [30]
        center.changePlaybackRateCommand.supportedPlaybackRates = BookSpeeds.choices.map { NSNumber(value: $0) }
        on(center.playCommand) { await $0.resume() }
        on(center.pauseCommand) { await $0.pause() }
        on(center.togglePlayPauseCommand) { await $0.toggle() }
        on(center.skipBackwardCommand) { $0.skip(by: -15) }
        on(center.skipForwardCommand) { $0.skip(by: 30) }
        on(center.nextTrackCommand) { $0.nextChapter() }
        on(center.previousTrackCommand) { $0.previousChapter() }
        center.changePlaybackRateCommand.addTarget { @Sendable [weak self] event in
            guard let change = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            let rate = Double(change.playbackRate)
            Task { @MainActor in self?.player.setSpeed(rate) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let change = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = change.positionTime
            Task { @MainActor in self?.player.seek(to: time) }
            return .success
        }
    }

    /// MediaPlayer doesn't promise which queue it calls on, so nothing here assumes the main one.
    private func on(_ command: MPRemoteCommand, _ act: @escaping @MainActor (Player) async -> Void) {
        command.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in
                if let player = self?.player { await act(player) }
            }
            return .success
        }
    }

    /// Empties the lock screen and lets go of its buttons, for signing out.
    func clear() {
        artwork = nil
        artworkFor = nil
        for command in Self.commands { command.removeTarget(nil) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private static var commands: [MPRemoteCommand] {
        let center = MPRemoteCommandCenter.shared()
        return [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
                center.skipBackwardCommand, center.skipForwardCommand, center.nextTrackCommand,
                center.previousTrackCommand, center.changePlaybackRateCommand, center.changePlaybackPositionCommand]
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
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying && !player.isWaiting ? player.speed : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: player.speed,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        if let chapter = player.chapter, let index = player.chapterIndex {
            info[MPMediaItemPropertyAlbumTitle] = chapter.title
            info[MPNowPlayingInfoPropertyChapterNumber] = index
            info[MPNowPlayingInfoPropertyChapterCount] = player.chapters.count
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(for id: String) {
        artworkFor = id
        artwork = nil
        let client = self.client
        Task { [weak self] in
            guard let data = try? await client.cover(of: id, width: 600), let image = PlatformImage(data: data) else { return }
            guard let self, self.artworkFor == id else { return }
            self.artwork = Self.artwork(image)
        }
    }

    /// MediaPlayer asks for the image on a queue of its own.
    static func artwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }
}
