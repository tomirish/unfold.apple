import Foundation
import UnfoldKit

/// The tabs along the bottom, or along the top or side of a wide screen.
enum MainTab: Hashable {
    case home, library, stats, settings, search
}

/// Where the person is: the tab, and what is open in each. One per signed-in window. The views are
/// laid out again when the phone folds, turns or shows the player beside them, and this stays.
@MainActor
@Observable
final class Navigation {
    var tab = MainTab.home
    /// The books opened from Home and from Search, and the one chosen in the Library.
    var homePath: [String] = []
    var searchPath: [String] = []
    var chosenBook: String?
    /// What is typed in Search.
    var query = ""
    /// Now Playing, over everything.
    var nowPlaying: NowPlayingRequest?
    /// On a wide screen: the player keeps the left half, with the tabs on the right.
    var isPlayerBeside = false

    /// Opens Now Playing, unless the player is on the screen already.
    func openPlayer(isWide: Bool) {
        if !(isPlayerBeside && isWide) { nowPlaying = NowPlayingRequest(panel: nil) }
    }
}

/// The book the small bar above the tabs is about: the one loaded, or else the one heard last. Nil
/// before any book was started.
struct CurrentBook: Equatable {
    let id: String
    let title: String
    /// "9 h 55 min left".
    let left: String
    /// How much of the book was heard, 0 to 1.
    let heard: Double

    @MainActor init?(player: Player, library: LibraryModel) {
        if let session = player.session {
            id = session.libraryItemId
            title = session.displayTitle ?? ""
            left = DurationText.length(player.remainingAtSpeed) + " left"
            heard = min(1, player.elapsed / max(1, player.duration))
        } else if let book = library.continueListening.first {
            id = book.id
            title = book.title
            left = library.leftText(for: book)
            heard = min(1, (library.progress[book.id]?.currentTime ?? 0) / max(1, book.duration))
        } else {
            return nil
        }
    }
}
