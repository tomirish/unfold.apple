/// The books in progress as cards side by side, one on the screen at a time. The listener's finger decides which:
/// a book that starts to play moves no card while they are looked at. The order is made anew when the page
/// is opened or comes back.
public struct CardDeck: Equatable, Sendable {
    public private(set) var ids: [String] = []
    /// The card on the screen.
    public private(set) var chosen: String?
    /// The book heard last when its card was shown. Another one since then was started elsewhere.
    private var latest: String?

    public init() {}

    /// The page is opened, or back on the screen: `new` in its order, the latest heard first. A book started
    /// elsewhere meanwhile is the one on the screen, else the one that was.
    public mutating func open(_ new: [String]) {
        if new.first != latest || chosen.map(new.contains) != true { chosen = new.first }
        latest = new.first
        ids = new
    }

    /// The books changed under the listener's eyes: each card stays in its place, a new one comes last, and
    /// where the one on the screen has gone, the one that took its place is shown.
    public mutating func follow(_ new: [String]) {
        guard !ids.isEmpty else { return open(new) }
        let place = chosen.flatMap(ids.firstIndex) ?? 0
        let kept = ids.filter(new.contains)
        ids = kept + new.filter { !kept.contains($0) }
        if chosen.map(ids.contains) != true { chosen = ids.isEmpty ? nil : ids[min(place, ids.count - 1)] }
    }

    public mutating func show(_ id: String) { if ids.contains(id) { chosen = id } }

    /// Started on the page itself: coming back finds the card that was left, not this one.
    public mutating func started(_ id: String) { latest = id }
}
