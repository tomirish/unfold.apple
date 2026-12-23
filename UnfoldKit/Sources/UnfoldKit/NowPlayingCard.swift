import Foundation

/// What the Lock Screen, Control Center, the car and a speaker show of the book playing. The bar
/// follows the chapter, as in the player, and a line of text carries the whole book.
public struct NowPlayingCard: Equatable, Sendable {
    public let bookID: String
    public let title: String
    public let line: String
    public let author: String
    public let speed: Double
    /// The sound is on: the system moves the bar by itself.
    public let isMoving: Bool
    public let chapter: Int?
    public let chapterCount: Int
    /// Seconds into the bar.
    public let elapsed: Double
    /// Where the bar begins, in the book.
    public var start: Double { span.lowerBound }
    public var length: Double { span.upperBound - span.lowerBound }

    let span: ClosedRange<Double>
    let left: String

    @MainActor init?(_ player: Player) {
        guard let session = player.session else { return nil }
        bookID = session.libraryItemId
        author = session.displayAuthor ?? ""
        speed = player.speed
        isMoving = player.isPlaying && !player.isWaiting
        chapterCount = player.chapters.count
        left = DurationText.length(player.remainingAtSpeed) + " left"
        let book = session.displayTitle ?? ""
        let heard = "\(Int(player.elapsed / max(player.duration, 1) * 100))% · \(left)"
        if let chapterSpan = player.chapterSpan, let index = player.chapters.index(at: chapterSpan.lowerBound) {
            let name = player.chapters[index].title.trimmingCharacters(in: .whitespaces)
            span = chapterSpan
            chapter = index
            title = name.isEmpty ? "Chapter \(index + 1)" : name
            line = Self.line(heard, book)
        } else {
            span = 0...max(player.duration, 1)
            chapter = nil
            title = book
            line = Self.line(heard, author)
        }
        elapsed = min(max(0, player.elapsed - span.lowerBound), span.upperBound - span.lowerBound)
    }

    /// The second line. A small screen cuts its end off, so the numbers come first.
    private static func line(_ heard: String, _ name: String) -> String { name.isEmpty ? heard : "\(heard) · \(name)" }

    /// Whether this says the same, apart from how far it is. The percent waits for the minute to change.
    fileprivate func saysTheSame(as other: NowPlayingCard) -> Bool {
        bookID == other.bookID && title == other.title && author == other.author && left == other.left && speed == other.speed
            && isMoving == other.isMoving && chapter == other.chapter && chapterCount == other.chapterCount && span == other.span
    }
}

/// Tells the system about the book playing only when there is news: told every second, it stops
/// listening. Between two cards it moves the bar by itself.
@MainActor
public final class NowPlayingFeed {
    public enum Update: Equatable {
        case same, empty
        case card(NowPlayingCard)
    }

    private let player: Player
    private let uptime: @MainActor () -> Double
    private var shown: NowPlayingCard?
    private var shownAt = 0.0
    /// The system has moved its bar by itself.
    private var wasDragged = false

    public init(player: Player, uptime: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.player = player
        self.uptime = uptime
    }

    /// Call about once a second.
    public func update() -> Update {
        guard let card = NowPlayingCard(player) else {
            defer { shown = nil }
            return shown == nil ? .same : .empty
        }
        if !wasDragged, let shown, card.saysTheSame(as: shown) {
            let there = shown.elapsed + (shown.isMoving ? (uptime() - shownAt) * shown.speed : 0)
            if abs(card.elapsed - min(there, shown.length)) < 2 { return .same }
        }
        shown = card
        shownAt = uptime()
        wasDragged = false
        return .card(card)
    }

    /// The bar outside Unfold was moved, to these seconds of it. It means the chapter it showed, which
    /// may be over by now.
    public func slide(to seconds: Double) {
        wasDragged = true
        guard let shown, player.session?.libraryItemId == shown.bookID else { return }
        player.slide(to: shown.span.lowerBound + seconds, in: shown.chapter == nil ? nil : shown.span)
    }
}
