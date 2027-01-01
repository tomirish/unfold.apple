import SwiftUI
import UnfoldKit

/// The tabs along the bottom, or along the top or side of a wide screen.
enum MainTab: Hashable {
    case library, profile, settings
}

/// The pages behind the rows of Settings, in their order.
enum SettingsPage: Hashable {
    case playback, sleep, downloads, appearance, server, about

    var title: String {
        switch self {
        case .playback: "Playback"
        case .sleep: "Sleep Timer"
        case .downloads: "Downloads"
        case .appearance: "Appearance"
        case .server: "Server"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .playback: "play.circle"
        case .sleep: "moon.zzz"
        case .downloads: "arrow.down.circle"
        case .appearance: "paintpalette"
        case .server: "server.rack"
        case .about: "info.circle"
        }
    }
}

/// What the Mac's sidebar has a row for: the books in progress, all of them or a list, Profile, and the server's accounts.
enum SidebarPage: Hashable {
    case started, list(BookLayouts.Screen), profile, users
}

/// Where the person is: the tab, and what is open in each. One per signed-in window. The views are
/// laid out again when the phone folds or turns, and this stays.
@MainActor
@Observable
final class Navigation {
    var tab = MainTab.library
    /// What is open from Profile and in the Library, the last one on top.
    var profilePath: [LibraryStop] = [] { didSet { forgetStrips() } }
    var libraryPath: [LibraryStop] = [] { didSet { forgetStrips() } }
    @ObservationIgnored private var strips: [Shelf.ID: StripPlace] = [:]
    /// Which of the recent books lies open on Profile.
    let recentStrip = StripPlace()
    /// What is open from Settings.
    var settingsPage: SettingsPage?
    /// The books, or the list in their place. Unfold starts with the books: the current one is above them.
    var libraryPage = BookLayouts.Screen.books
    /// The search is open, in the place of the page.
    var isSearching = false
    /// A list, or the search, on top of the Library's main page. Going from one list to the next stays one step from there.
    enum LibraryTop: Hashable { case search, list(BookLayouts.Screen) }
    var libraryTop: LibraryTop? { isSearching ? .search : libraryPage == .books ? nil : .list(libraryPage) }
    /// The page beside the Mac's sidebar. The search lies over it.
    private(set) var sidebarPage = SidebarPage.list(.books)
    /// The row that is marked in the sidebar: none during the search, which any row ends, the one it began from too.
    var sidebarRow: SidebarPage? {
        get { isSearching ? nil : sidebarPage }
        set {
            guard let newValue else { return }
            closeEverything()
            isSearching = false
            libraryPath = []
            profilePath = []
            sidebarPage = newValue
        }
    }
    /// Which lists the Library shows, and in which order.
    var lists: ListLayout {
        didSet {
            lists.keep(in: defaults)
            if libraryPage != .books, !lists[libraryPage] { libraryPage = .books }
        }
    }
    /// The books in progress, and the one on the screen.
    var deck = CardDeck()
    /// Whether their cards are scrolled into view, where the page has them.
    var areCardsInView = false
    /// Where the Library shows its list beside the player: the list is put away, and the player has all the room.
    var isListHidden: Bool {
        didSet { defaults.set(isListHidden, forKey: Self.listKey) }
    }
    /// The same for the rows of Settings, on their own: a list put away to look at covers must not take the
    /// way to the settings with it.
    var areSettingsRowsHidden: Bool {
        didSet { defaults.set(areSettingsRowsHidden, forKey: Self.rowsKey) }
    }
    let layouts: BookLayouts
    let places = ScrollPlaces()
    private let defaults: UserDefaults
    /// The second has the name from when Settings was Profile: a choice made then stays.
    static let listKey = "libraryListHidden", rowsKey = "profileRowsHidden"
    /// Now Playing, over everything. This and `bookPage` are the only two things opened over the tabs,
    /// for the bar, a book's page and a tap on a widget alike, and never both at once. A PDF or an ebook lies over either.
    var nowPlaying: NowPlayingRequest? {
        didSet { if nowPlaying != nil { isCovered = true } }
    }
    /// From its opening until it is gone from the screen, which is a moment after `nowPlaying` is nil again.
    private(set) var isCovered = false
    /// A book's own page over the tabs, for a book that isn't loaded.
    var bookPage: BookPageRequest?
    /// What a PDF or an ebook was opened from, and lies over until it is closed.
    enum Under { case tabs, player, bookPage }
    private(set) var file: OpenedBookFile?
    private(set) var under = Under.tabs
    /// The player opens once the page or the file over the tabs has gone.
    private var playerIsNext = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layouts = BookLayouts(defaults: defaults)
        lists = ListLayout(from: defaults)
        isListHidden = defaults.bool(forKey: Self.listKey)
        areSettingsRowsHidden = defaults.bool(forKey: Self.rowsKey)
    }

    /// Shows the books or a list, from its box or its word in the line.
    func go(to page: BookLayouts.Screen) {
        isSearching = false
        libraryPage = page
    }

    /// Something was typed in the Mac's search field, which is always there: what it finds goes over all that was opened
    /// in the Library. With nothing in the field the page is back.
    func typed(_ query: String) {
        isSearching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        if isSearching { libraryPath = [] }
    }

    /// A tab was tapped. The one that is open goes back to its main page: the system sees to that, but not in the half of
    /// a wide Library.
    func tapped(_ tapped: MainTab, isWide: Bool) {
        if isWide, tab == .library, tapped == .library { go(to: .books) }
        tab = tapped
    }

    /// The downloaded books, from Settings: a list of the Library, or a page of its own where that list is hidden.
    func showDownloads() {
        tab = .library
        libraryPath = lists[.downloads] ? [] : [.downloads]
        guard lists[.downloads] else { return }
        go(to: .downloads)
        if isListHidden { isListHidden = false }
    }

    /// The button on a book's card: it plays or pauses, and the page stays as it is.
    func resume(_ id: String, with player: Player) async {
        deck.started(id)
        if player.session?.libraryItemId == id { await player.toggle() } else { await player.play(id) }
    }

    /// Whether this book, the one in the small bar, is on the screen in larger form: then the bar says nothing new.
    /// `isWide` when the Library has its two halves: the player is in the right one until something is opened there.
    /// In a narrow one it is the book's card. Not under the player over everything: a bar that goes meanwhile
    /// leaves the menu of a phone unfolded under it at the bottom.
    func showsCurrentBook(_ bookID: String?, isWide: Bool) -> Bool {
        guard tab == .library, libraryPath.isEmpty, !isCovered else { return false }
        return isWide || (areCardsInView && deck.chosen == bookID && libraryPage == .books && !isSearching)
    }

    /// Shows the player: in a wide Library beside the list, where what was opened makes room for it, and over
    /// everything elsewhere. A page over the tabs goes first.
    func openPlayer(isWide: Bool) {
        if file != nil {
            playerIsNext = true
            file = nil
        } else if bookPage != nil {
            playerIsNext = true
            bookPage = nil
        } else if isWide, tab == .library {
            libraryPath = []
        } else if nowPlaying == nil {
            nowPlaying = NowPlayingRequest()
        }
    }

    /// The player over everything was closed. Opened on a folded phone, it can lie over a wide Library: the same
    /// player without the list would look as if nothing had closed.
    func playerClosed(isWide: Bool) {
        isCovered = false
        if isWide, tab == .library, libraryPath.isEmpty, isListHidden { isListHidden = false }
    }

    /// The page over the tabs has gone.
    func bookPageClosed(isWide: Bool) {
        guard playerIsNext else { return }
        playerIsNext = false
        openPlayer(isWide: isWide)
    }

    /// Shows a PDF or an ebook over all that is open.
    func open(_ file: OpenedBookFile) {
        under = nowPlaying != nil ? .player : bookPage != nil ? .bookPage : .tabs
        if under == .tabs { isCovered = true }
        self.file = file
    }

    /// The file, for what it lies over.
    func file(over under: Under) -> Binding<OpenedBookFile?> {
        Binding { self.under == under ? self.file : nil } set: { self.file = $0 }
    }

    /// The file has gone.
    func fileClosed(isWide: Bool) {
        if under == .tabs { isCovered = false }
        guard playerIsNext else { return }
        playerIsNext = false
        openPlayer(isWide: isWide)
    }

    /// Shows a book over what is open: the player when it is loaded, else its page. Nothing plays by
    /// this. What is over the tabs already stays.
    func show(_ bookID: String, isLoaded: Bool, isWide: Bool) {
        guard nowPlaying == nil, bookPage == nil else { return }
        if isLoaded { openPlayer(isWide: isWide) } else { bookPage = BookPageRequest(id: bookID) }
    }

    /// Opens a series in the Library, on top of what is open there. The player and a page over the tabs
    /// go.
    func openSeries(_ id: Shelf.ID) {
        closeEverything()
        // Beside the Mac's sidebar only a page of the Library has room for one.
        if case .list = sidebarPage {} else { sidebarPage = .list(.books) }
        Self.goToSeries(id, in: &libraryPath)
        tab = .library
    }

    /// Opens a series from a book, or goes back to it where the book was opened from it.
    static func goToSeries(_ id: Shelf.ID, in path: inout [LibraryStop]) {
        if let place = path.lastIndex(of: .shelf(id)) {
            path.removeSubrange((place + 1)...)
        } else {
            path.append(.shelf(id))
        }
    }

    /// Which cover lies open on a series' page, kept as long as the page is open somewhere.
    func strip(of id: Shelf.ID) -> StripPlace {
        if let strip = strips[id] { return strip }
        let strip = StripPlace()
        strips[id] = strip
        return strip
    }

    private func forgetStrips() {
        strips = strips.filter { id, _ in [profilePath, libraryPath].contains { $0.contains(.shelf(id)) } }
    }

    func closeEverything() {
        playerIsNext = false
        file = nil
        nowPlaying = nil
        bookPage = nil
    }
}

/// Something opened from the Library, Profile or a search: a book, a series, author or narrator, a list, all that is
/// downloaded, up next or in Discover. From Profile also Listening Stats and all finished books.
enum LibraryStop: Hashable {
    case book(String), shelf(Shelf.ID), list(BookList.ID), downloads, upNext, discover, stats, finishedBooks
}

/// How far each page of the Library was scrolled, by what was at its top. Nothing is drawn again for it.
@MainActor
final class ScrollPlaces {
    private var top: [BookLayouts.Screen: String] = [:]

    /// `first` is what the page begins with: there, what stands above it is to be seen as well.
    func binding(_ page: BookLayouts.Screen, first: String?) -> Binding<String?> {
        Binding { self.top[page] == first ? nil : self.top[page] } set: { self.top[page] = $0 }
    }

    /// The page is in another order, and begins at its top.
    func forget(_ page: BookLayouts.Screen) { top[page] = nil }
}

/// Opens Now Playing.
struct NowPlayingRequest: Identifiable {
    let id = UUID()
}

struct BookPageRequest: Identifiable {
    let id: String
}
