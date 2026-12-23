import SwiftUI
import UnfoldKit

/// The signed-in app: the tabs, the current book in a small bar with them, and Now Playing over
/// everything. On a wide screen the player can keep the left half, with the tabs on the right.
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
        GeometryReader { space in
            HStack(spacing: 0) {
                if showsPlayerBeside {
                    PlayerSidebar(player: player, client: client, close: { navigation.isPlayerBeside = false }) { panel in
                        navigation.nowPlaying = NowPlayingRequest(panel: panel)
                    }
                    .frame(width: space.size.width / 2)
                    Divider()
                }
                // Always here, so opening the player beside it loses nobody's place in a list.
                tabs.environment(\.horizontalSizeClass, showsPlayerBeside ? .compact : width)
            }
        }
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
            }
        }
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
                HomeView(library: library, player: player, client: client, path: $navigation.homePath, openPlayer: openPlayer)
            }
            Tab("Library", systemImage: "books.vertical", value: MainTab.library) {
                LibraryView(library: library, player: player, client: client, selection: $navigation.chosenBook, openPlayer: openPlayer)
            }
            Tab("Stats", systemImage: "chart.bar", value: MainTab.stats) {
                NavigationStack { StatsView(client: client, library: library) }
            }
            Tab("Settings", systemImage: "gearshape", value: MainTab.settings) {
                SettingsView()
            }
            Tab(value: MainTab.search, role: .search) {
                SearchView(library: library, player: player, client: client, navigation: navigation, openPlayer: openPlayer)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .currentBookBar(isShown: hasCurrentBook && !showsPlayerBeside) {
            CurrentBookBar(library: library, player: player, client: client) { show($0) }
                .matchedTransitionSource(id: "player", in: playerZoom)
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
