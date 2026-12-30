import SwiftUI
import UnfoldKit

/// The signed-in app: the tabs, the current book in a small bar with them, and Now Playing over
/// everything. On a wide screen the player can keep the left half, with the page on the right.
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isWide: Bool { width == .regular }
    private var showsPlayerBeside: Bool { isWide && navigation.isPlayerBeside && player.session != nil }

    var body: some View {
        let _ = Redraws.count("MainView")
        tabs
            .fullScreenCover(item: $navigation.nowPlaying) { request in
                NowPlayingView(player: player, client: client, panel: request.panel) { navigation.isPlayerBeside = true }
                    .navigationTransition(.zoom(sourceID: "player", in: playerZoom))
            }
            .sheet(item: $navigation.bookPage, onDismiss: { navigation.bookPageClosed(isWide: isWide) }) { page in
                NavigationStack {
                    BookView(bookID: page.id, player: player, client: client, openPlayer: openPlayer)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close", systemImage: "xmark") { navigation.bookPage = nil }
                            }
                        }
                        // The one over the tabs is under this page.
                        .safeAreaInset(edge: .bottom, spacing: 0) { PlayerNotice() }
                }
            }
            .environment(\.openSeries) { navigation.openSeries($0) }
            .environment(navigation)
            .animation(reduceMotion ? nil : .smooth, value: showsPlayerBeside)
            .onChange(of: tappedBook, initial: true) { showTappedBook() }
            .onChange(of: app.isSigningOut) { navigation.closeEverything() }
            .task {
                library.downloadedIDs = Set(app.downloads.downloaded.map(\.id))
                await library.load()
                await app.sendOfflineListening()
            }
            .onChange(of: app.downloads.downloaded) { _, now in library.downloadedIDs = Set(now.map(\.id)) }
    }

    private var tabs: some View {
        TabView(selection: $navigation.tab) {
            Tab("Home", systemImage: "house", value: MainTab.home) {
                beside(.home) {
                    HomeView(library: library, player: player, client: client, path: $navigation.homePath, openPlayer: openPlayer)
                }
            }
            Tab("Library", systemImage: "books.vertical", value: MainTab.library) {
                beside(.library) {
                    if let browse = app.browse {
                        LibraryView(library: library, browse: browse, player: player, client: client, navigation: navigation,
                                    isWide: isWide && !showsPlayerBeside, openPlayer: openPlayer)
                    }
                }
            }
            Tab("Stats", systemImage: "chart.bar", value: MainTab.stats) {
                beside(.stats) {
                    NavigationStack(path: $navigation.statsPath) {
                        StatsView(client: client, library: library, model: app.stats, isOpen: navigation.tab == .stats) { navigation.statsPath.append(.book($0)) }
                            .navigationDestination(for: LibraryStop.self) { stop in
                                if let browse = app.browse {
                                    LibraryStopPage(stop: stop, tools: LibraryTools(library: library, browse: browse, player: player, client: client) {
                                        navigation.statsPath.append($0)
                                    }, path: $navigation.statsPath, openPlayer: openPlayer)
                                }
                            }
                    }
                }
            }
            Tab("Profile", systemImage: "person.crop.circle", value: MainTab.profile) {
                beside(.profile) {
                    ProfileView(player: player, client: client, navigation: navigation, isWide: isWide && !showsPlayerBeside)
                }
            }
            Tab(value: MainTab.search, role: .search) {
                beside(.search) {
                    if let browse = app.browse {
                        SearchView(library: library, browse: browse, player: player, client: client, navigation: navigation,
                                   openPlayer: openPlayer)
                    }
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .currentBookBar(isShown: hasCurrentBook && !showsPlayerBeside) {
            CurrentBookBar(library: library, player: player, client: client) { show($0) }
                .matchedTransitionSource(id: "player", in: playerZoom)
        }
    }

    /// A page, with the player in the left half when it is kept there. Inside the tab, because the
    /// system hides the menu of tabs that have only half the window.
    private func beside(_ tab: MainTab, @ViewBuilder page: @escaping () -> some View) -> some View {
        GeometryReader { space in
            HStack(spacing: 0) {
                if showsPlayerBeside {
                    Group {
                        // Only in the tab on screen: it follows the book each second.
                        if navigation.tab == tab {
                            PlayerSidebar(player: player, client: client, close: { navigation.isPlayerBeside = false }) { panel in
                                navigation.nowPlaying = NowPlayingRequest(panel: panel)
                            }
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: space.size.width / 2)
                    Divider().ignoresSafeArea()
                }
                // Always here, so opening the player beside it loses nobody's place in a list.
                page().safeAreaInset(edge: .bottom, spacing: 0) {
                    if navigation.tab == tab, navigation.bookPage == nil { PlayerNotice() }
                }
            }
        }
    }

    private var hasCurrentBook: Bool { player.session != nil || !library.continueListening.isEmpty }

    private func openPlayer() { navigation.openPlayer(isWide: isWide) }

    private func show(_ bookID: String) {
        navigation.show(bookID, isLoaded: player.session?.libraryItemId == bookID, isWide: isWide)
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

private extension View {
    /// The system's place for it, just above the tab bar. iOS 26.0 can't switch it off, so there it
    /// comes with the first book.
    @ViewBuilder func currentBookBar(isShown: Bool, @ViewBuilder content: () -> some View) -> some View {
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: isShown, content: content)
        } else if isShown {
            tabViewBottomAccessory(content: content)
        } else {
            self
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
