import Foundation
import Observation

/// Mark as Finished, and Undo. Marking stops the book; undoing puts it back where it was.
@MainActor
@Observable
public final class FinishModel {
    /// The book just marked, while it can be undone.
    public struct Marked: Equatable, Sendable {
        let session: PlaybackSession
        public let place: Double

        public var bookID: String { session.libraryItemId }
        public var title: String { session.displayTitle ?? "" }
    }

    public private(set) var marked: Marked?

    private let player: Player
    private let playback: OfflinePlayback
    private var sending: Task<Void, Never>?

    public init(player: Player, playback: OfflinePlayback) {
        self.player = player
        self.playback = playback
    }

    /// Stops the book that is playing and calls it finished, here at once and on the server when it can.
    public func markFinished() async {
        guard let session = await player.leave() else { return }
        let place = player.elapsed
        marked = Marked(session: session, place: place)
        player.history?.note(.finished, in: session.libraryItemId, from: place, to: place)
        await playback.finish(session, at: place, device: player.device)
        tell(session, place, isFinished: true)
        send(session.libraryItemId)
    }

    /// Not finished after all.
    public func undo() async {
        guard let marked else { return }
        self.marked = nil
        // It plays again already, from the beginning.
        if player.session?.libraryItemId == marked.bookID { return player.seek(to: marked.place) }
        await playback.unfinish(marked.session, at: marked.place, device: player.device)
        tell(marked.session, marked.place, isFinished: false)
        send(marked.bookID)
    }

    /// The time for Undo is over.
    public func forget() { marked = nil }

    private func tell(_ book: PlaybackSession, _ place: Double, isFinished: Bool) {
        player.onPlace?(MediaProgress(libraryItemId: book.libraryItemId, currentTime: place, duration: book.duration,
                                      isFinished: isFinished))
    }

    private func send(_ bookID: String) {
        let before = sending
        sending = Task { [playback] in
            await before?.value
            await playback.deliver(bookID)
        }
    }

    /// Waits for the sending under way.
    func settled() async { await sending?.value }
}
