import SwiftUI
import UnfoldKit

/// The signed-in app: the tabs, the current book in a small bar with them, and Now Playing over
/// everything. On a wide screen the player can keep the left half, with the tabs on the right.
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Bindable var library: LibraryModel
    let player: Player
    let client: ABSClient
    @State private var navigation = Navigation()
    @Namespace private var playerZoom
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsPlayerBeside: Bool { width == .regular && navigation.isPlayerBeside && player.session != nil }

    var body: some View {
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
        .animation(reduceMotion ? nil : .smooth, value: showsPlayerBeside)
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
        .currentBookBar(isShown: current != nil && !showsPlayerBeside) {
            if let current {
                MiniPlayerBar(book: current, player: player, client: client, open: openPlayer)
                    .matchedTransitionSource(id: "player", in: playerZoom)
            }
        }
    }

    private var current: CurrentBook? { CurrentBook(player: player, library: library) }

    private func openPlayer() { navigation.openPlayer(isWide: width == .regular) }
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

/// Opens Now Playing, optionally on one of its panels.
struct NowPlayingRequest: Identifiable {
    let id = UUID()
    let panel: PlayerPanel?
}
