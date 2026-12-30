import Foundation
import Observation

/// What is told of a book when it is marked.
public struct MarkedBook: Equatable, Sendable {
    public let id: String
    public let title: String
    let author: String
    let duration: Double

    public init(id: String, title: String, author: String, duration: Double) {
        self.id = id
        self.title = title
        self.author = author
        self.duration = duration
    }

    init(_ session: PlaybackSession) {
        self.init(id: session.libraryItemId, title: session.displayTitle ?? "", author: session.displayAuthor ?? "", duration: session.duration)
    }
}

/// Mark as Finished, Mark as Not Finished, and Undo. Marking the book that plays stops it; any other is marked
/// where it is, and nothing plays. Undoing puts a book back where it was.
@MainActor
@Observable
public final class FinishModel {
    /// The book just marked, while it can be undone.
    public struct Marked: Equatable, Sendable {
        let book: MarkedBook
        /// What it was marked as.
        public let isFinished: Bool
        /// What was known of it before. Nil for a book never begun.
        let before: KnownPlace?

        public var bookID: String { book.id }
        public var title: String { book.title }
        public var place: Double { before?.time ?? 0 }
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
        let place = player.elapsed, book = MarkedBook(session)
        marked = Marked(book: book, isFinished: true, before: KnownPlace(time: place, updatedAt: 0, isFinished: false))
        player.history?.note(.finished, in: book.id, from: place, to: place)
        await playback.finish(book, at: place, device: player.device)
        tell(book, place, isFinished: true)
        send(book.id)
    }

    /// Calls a book finished, playing or not.
    public func markFinished(_ book: MarkedBook) async {
        if player.session?.libraryItemId == book.id { return await markFinished() }
        let before = begun(book)
        marked = Marked(book: book, isFinished: true, before: before)
        await playback.finish(book, at: before?.time ?? 0, device: player.device)
        tell(book, before?.time ?? 0, isFinished: true)
        send(book.id)
    }

    /// Takes the mark off a book that is not playing. The server puts it at its beginning then, unless it never
    /// heard of the mark.
    public func markNotFinished(_ book: MarkedBook) async {
        guard player.session?.libraryItemId != book.id else { return }
        let place = playback.placeUnderMark(of: book.id) ?? 0
        marked = Marked(book: book, isFinished: false, before: begun(book))
        await playback.unfinish(book, at: place, device: player.device)
        tell(book, place, isFinished: false)
        send(book.id)
    }

    /// As it was before the mark.
    public func undo() async {
        guard let marked else { return }
        self.marked = nil
        let book = marked.book
        // It plays again already, from the beginning.
        if player.session?.libraryItemId == book.id {
            if marked.isFinished { player.seek(to: marked.place) }
            return
        }
        if marked.isFinished {
            await playback.unfinish(book, at: marked.before?.time, device: player.device)
        } else {
            await playback.finish(book, at: marked.place, on: marked.before?.finishedAt, device: player.device)
        }
        tell(book, marked.place, isFinished: !marked.isFinished, at: marked.before?.updatedAt)
        send(book.id)
    }

    /// The time for Undo is over.
    public func forget() { marked = nil }

    private func begun(_ book: MarkedBook) -> KnownPlace? {
        playback.lastPlace(of: book.id).flatMap { $0.time > 0 || $0.isFinished ? $0 : nil }
    }

    private func tell(_ book: MarkedBook, _ place: Double, isFinished: Bool, at time: Double? = nil) {
        player.onPlace?(MediaProgress(libraryItemId: book.id, currentTime: place, duration: book.duration, isFinished: isFinished,
                                      lastUpdate: time == 0 ? nil : time))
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
