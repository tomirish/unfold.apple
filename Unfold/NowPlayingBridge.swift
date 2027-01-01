import MediaPlayer
import SwiftUI
import UnfoldKit

/// The lock screen, Control Center and headphone controls, kept in step with the player.
@MainActor
final class NowPlayingBridge {
    private let player: Player
    private let client: ABSClient
    private let store: DownloadStore
    private(set) var artwork: MPMediaItemArtwork?
    private var artworkFor: String?
    /// The book whose cover is on its way.
    private var artworkComing: String?
    /// What the system was told last.
    private var card: NowPlayingCard?
    private var applied: Applied?
    let feed: NowPlayingFeed

    init(player: Player, client: ABSClient, store: DownloadStore) {
        feed = NowPlayingFeed(player: player)
        self.player = player
        self.client = client
        self.store = store
        let center = MPRemoteCommandCenter.shared()
        center.changePlaybackRateCommand.supportedPlaybackRates = BookSpeeds.choices.map { NSNumber(value: $0) }
        on(center.playCommand) { await $0.resume() }
        on(center.pauseCommand) { await $0.pause() }
        on(center.togglePlayPauseCommand) { await $0.toggle() }
        on(center.skipBackwardCommand) { $0.skipBack() }
        on(center.skipForwardCommand) { $0.skipForward() }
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
            Task { @MainActor in self?.feed.slide(to: time) }
            return .success
        }
        applySettings()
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
        artworkComing = nil
        card = nil
        for command in Self.commands { command.removeTarget(nil) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private static var commands: [MPRemoteCommand] {
        let center = MPRemoteCommandCenter.shared()
        return [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
                center.skipBackwardCommand, center.skipForwardCommand, center.nextTrackCommand,
                center.previousTrackCommand, center.changePlaybackRateCommand, center.changePlaybackPositionCommand]
    }

    /// Called once a second by the app. The system hears of it only when there is news.
    func refresh() {
        applySettings()
        switch feed.update() {
        case .same:
            return
        case .empty:
            card = nil
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        case .card(let new):
            let starts = new.isMoving && card?.isMoving != true
            card = new
            if artworkFor != new.bookID {
                artworkFor = new.bookID
                artwork = nil
                loadMissingArtwork()
            } else if starts {
                loadMissingArtwork()
            }
            write()
        }
    }

    /// The skip lengths and the lock, on the buttons and the bar outside Unfold. Only when they change.
    private func applySettings() {
        let now = Applied(back: player.settings.skipBack, forward: player.settings.skipForward, isBarLocked: player.settings.isBarLocked)
        guard now != applied else { return }
        applied = now
        let center = MPRemoteCommandCenter.shared()
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: now.back)]
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: now.forward)]
        center.changePlaybackPositionCommand.isEnabled = !now.isBarLocked
    }

    private struct Applied: Equatable {
        let back: Int, forward: Int, isBarLocked: Bool
    }

    /// The two lines are the title and the artist. The Lock Screen leaves out the album, which the car can show.
    private func write() {
        guard let card else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: card.title,
            MPMediaItemPropertyArtist: card.line,
            MPMediaItemPropertyAlbumTitle: card.last,
            MPMediaItemPropertyPlaybackDuration: card.length,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: min(max(0, player.elapsed - card.start), card.length),
            MPNowPlayingInfoPropertyPlaybackRate: card.isMoving ? card.speed : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: card.speed,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        if let chapter = card.chapter {
            info[MPNowPlayingInfoPropertyChapterNumber] = chapter
            info[MPNowPlayingInfoPropertyChapterCount] = card.chapterCount
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// The book's cover as the app's pages have it: kept, from its download, or else from the server. One that did not
    /// come is asked for again at the next Play and when the connection is back.
    func loadMissingArtwork() {
        guard let id = artworkFor, artwork == nil, artworkComing != id else { return }
        artworkComing = id
        Task { [weak self, client, store] in
            let image = await CoverStore.shared.image(for: id, pixels: 600, client: client, saved: store)
            guard let self, self.artworkFor == id else { return }
            self.artworkComing = nil
            guard let image else { return }
            self.artwork = Self.artwork(image)
            // The place has moved on since the last card, which is what the time below is for.
            self.write()
        }
    }

    /// MediaPlayer asks for the image on a queue of its own.
    static func artwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }
}
