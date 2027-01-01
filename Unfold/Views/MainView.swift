import SwiftUI
import UnfoldKit

/// The signed-in app: the tabs, the current book in a small bar with them, and Now Playing over
/// everything. In a wide Library the player is beside the list instead.
///
/// Nothing here reads where the book is: that changes every second, and would draw all the tabs again.
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Bindable var library: LibraryModel
    let player: Player
    let client: ABSClient
    /// The book on a widget that was tapped.
    @Binding var tappedBook: String?
    @State var navigation = Navigation()
    @Namespace private var playerZoom
    @Environment(\.horizontalSizeClass) private var width

    /// For the list and the book beside each other.
    @State private var hasRoomForTwo = false

    private var isWide: Bool { width == .regular && hasRoomForTwo }

    var body: some View {
        let _ = Redraws.count("MainView")
        tabs
            .onGeometryChange(for: Bool.self) { HalfPlace.hasRoomForTwo($0.size.width) } action: { hasRoomForTwo = $0 }
            .fullScreenCover(item: $navigation.nowPlaying, onDismiss: { navigation.playerClosed(isWide: isWide) }) { _ in
                NowPlayingView(player: player, client: client)
                    .modifier(file(over: .player))
                    .navigationTransition(.zoom(sourceID: "player", in: playerZoom))
            }
            .sheet(item: $navigation.bookPage, onDismiss: { navigation.bookPageClosed(isWide: isWide) }) { page in
                NavigationStack {
                    BookView(bookID: page.id, player: player, client: client, openPlayer: openPlayer)
                        .toolbar { DoneItem { navigation.bookPage = nil } }
                        // The one over the tabs is under this page.
                        .safeAreaInset(edge: .bottom, spacing: 0) { PlayerNotice() }
                }
                .modifier(file(over: .bookPage))
            }
            .modifier(file(over: .tabs))
            .environment(\.openSeries) { navigation.openSeries($0) }
            .environment(\.openFile) { navigation.open($0) }
            .environment(navigation)
            .onChange(of: tappedBook, initial: true) { showTappedBook() }
            .onChange(of: app.isSigningOut) { navigation.closeEverything() }
            .task {
                await library.load()
                await app.sendOfflineListening()
            }
    }

    private var tabs: some View {
        TabView(selection: tab) {
            Tab("Library", systemImage: "books.vertical", value: MainTab.library) {
                noticed(.library) {
                    if let browse = app.browse {
                        LibraryView(library: library, browse: browse, player: player, client: client, navigation: navigation,
                                    isWide: isWide, openPlayer: openPlayer)
                    }
                }
            }
            Tab("Profile", systemImage: "person.crop.circle", value: MainTab.profile) {
                noticed(.profile) {
                    ProfileTab(library: library, player: player, client: client, navigation: navigation, openPlayer: openPlayer)
                }
            }
            Tab("Settings", systemImage: "gearshape", value: MainTab.settings) {
                noticed(.settings) {
                    SettingsView(client: client, navigation: navigation, isWide: isWide)
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .currentBookBar(isShown: currentBook != nil, isOnPage: navigation.showsCurrentBook(currentBook, isWide: isWide)) {
            CurrentBookBar(library: library, player: player, client: client) { show($0) }
                .environment(\.isBarCovered, navigation.isCovered)
                .matchedTransitionSource(id: "player", in: playerZoom)
        }
    }

    private var tab: Binding<MainTab> {
        Binding { navigation.tab } set: { tapped in
            let wasSearching = navigation.isSearching
            navigation.tapped(tapped, isWide: isWide)
            if wasSearching, !navigation.isSearching { app.browse?.query = "" }
        }
    }

    /// A page with what did not work, or was just done, at its foot.
    private func noticed(_ tab: MainTab, @ViewBuilder page: () -> some View) -> some View {
        page().safeAreaInset(edge: .bottom, spacing: 0) {
            if navigation.tab == tab, navigation.bookPage == nil { PlayerNotice() }
        }
    }

    private var currentBook: String? { CurrentBook.id(player: player, library: library) }

    private func file(over under: Navigation.Under) -> FileCover {
        FileCover(under: under, navigation: navigation, library: library, player: player, client: client, isWide: isWide)
    }

    private func openPlayer() { navigation.openPlayer(isWide: isWide) }

    private func show(_ bookID: String) {
        navigation.show(bookID, isLoaded: player.session?.libraryItemId == bookID || isWaiting(bookID), isWide: isWide)
    }

    /// Nothing is loaded, and the player in the wide Library has this book ready to go on.
    private func isWaiting(_ bookID: String) -> Bool {
        isWide && navigation.tab == .library && player.session == nil && CurrentBook.idInPlayer(player: player, library: library) == bookID
    }

    /// Whatever is open over the tabs already stays: signing in again, too.
    private func showTappedBook() {
        guard let id = tappedBook else { return }
        tappedBook = nil
        let isSomethingOpen = UIApplication.shared.connectedScenes
            .contains { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController != nil }
        if !isSomethingOpen { show(id) }
    }
}

/// Profile, and what is opened from it.
struct ProfileTab: View {
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    @Bindable var navigation: Navigation
    let openPlayer: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack(path: $navigation.profilePath) {
            if let stats = app.stats {
                ProfileView(client: client, library: library, model: stats, strip: navigation.recentStrip) { stop in
                    switch stop {
                    case .book(let id): navigation.profilePath.append(.book(id))
                    case .stats: navigation.profilePath.append(.stats)
                    case .finishedBooks: navigation.profilePath.append(.finishedBooks)
                    }
                }
                .navigationDestination(for: LibraryStop.self) { stop in
                    if let browse = app.browse {
                        LibraryStopPage(stop: stop, tools: LibraryTools(library: library, browse: browse, player: player, client: client) {
                            navigation.profilePath.append($0)
                        }, path: $navigation.profilePath, openPlayer: openPlayer)
                    }
                }
            }
        }
    }
}

/// Shows the PDF or the ebook that was opened from here. Over a page or the player it has to come from that: what lies under
/// them can show nothing more.
private struct FileCover: ViewModifier {
    let under: Navigation.Under
    let navigation: Navigation
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    let isWide: Bool
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.fullScreenCover(item: navigation.file(over: under), onDismiss: { navigation.fileClosed(isWide: isWide) }) { file in
            BookFileScreen(file: file, library: library, player: player, client: client, app: app) { navigation.openPlayer(isWide: isWide) }
        }
    }
}

private extension View {
    /// The system's place for it, just above the tab bar. It goes while the player or its book's card is on the page. iOS 26.0
    /// can't switch it off, so there it comes with the first book and stays.
    @ViewBuilder func currentBookBar(isShown: Bool, isOnPage: Bool, @ViewBuilder content: () -> some View) -> some View {
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: isShown && !isOnPage, content: content)
        } else if isShown {
            tabViewBottomAccessory(content: content)
        } else {
            self
        }
    }
}

/// The bar's content, which follows the book each second so that nothing around it has to.
struct CurrentBookBar: View {
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    let open: (String) -> Void

    var body: some View {
        let _ = Redraws.count("CurrentBookBar")
        if let book = CurrentBook(player: player, library: library) {
            MiniPlayerBar(book: book, player: player, client: client) { open(book.id) }
        }
    }
}

/// How often the body of each larger view ran, for the test that a playing book redraws the small
/// bar and nothing else.
@MainActor
enum Redraws {
    #if DEBUG
    private(set) static var counts: [String: Int] = [:]
    static func count(_ view: String) { counts[view, default: 0] += 1 }
    #else
    static func count(_ view: String) {}
    #endif
}
