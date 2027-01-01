import SwiftUI
import UnfoldKit

/// The Mac window: a sidebar with every list, the page of one with what is opened from it, and the player bar along the
/// bottom. The pages are the iPad's; only what is around them is the Mac's.
struct MacLibraryView: View {
    @Environment(AppModel.self) private var app
    let library: LibraryModel
    @Bindable var browse: BrowseModel
    let player: Player
    let client: ABSClient
    @State var navigation = Navigation()
    /// The sidebar as it was left, for when the player closes.
    @State private var columns = NavigationSplitViewVisibility.automatic
    @State private var sidebar = KeptWidth()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // In its place, not over it: each has a toolbar of its own. What is open stays in `navigation`.
            if navigation.nowPlaying == nil {
                window
            } else {
                NowPlayingView(player: player, client: client).environment(\.closePlayer) { navigation.nowPlaying = nil }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: navigation.nowPlaying == nil)
        .environment(navigation)
        .environment(\.openFile) { openWindow(value: $0) }
        .environment(\.openSeries) { navigation.openSeries($0) }
        .onChange(of: browse.query) { navigation.typed(browse.query) }
        .onChange(of: navigation.isSearching) { if !navigation.isSearching { browse.query = "" } }
        .task {
            await library.load()
            await app.sendOfflineListening()
        }
        // For the numbers in the sidebar.
        .task(id: library.current?.id) { if browse.lists == nil { await browse.loadLists() } }
        .task(id: library.books) { if !browse.areEbooksUpToDate { await browse.loadEbooks() } }
    }

    private var window: some View {
        // Below the whole split view: a page opened in one of its columns takes that column over.
        VStack(spacing: 0) {
            NavigationSplitView(columnVisibility: $columns) {
                MacSidebar(navigation: navigation)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 >= 190 { sidebar.width = $0 } }
                    .navigationSplitViewColumnWidth(min: 190, ideal: sidebar.width)
            } detail: {
                content
            }
            .searchable(text: $browse.query, placement: .toolbar, prompt: SearchView.prompt)
            PlayerNotice()
            if player.session != nil {
                Divider()
                if player.movedFrom != nil {
                    MovedNotice(player: player).padding(6).frame(maxWidth: .infinity).background(.bar)
                }
                MacPlayerBar(player: player, client: client, open: openPlayer)
            }
        }
    }

    private func openPlayer() { navigation.openPlayer(isWide: false) }

    @ViewBuilder private var content: some View {
        if navigation.isSearching {
            stack { SearchView(browse: browse, tools: tools).navigationTitle("Search") }
        } else {
            switch navigation.sidebarPage {
            case .started:
                stack {
                    BookRows(books: library.continueListening, tools: tools)
                        .overlay {
                            if library.continueListening.isEmpty {
                                ContentUnavailableView("No Books Started", systemImage: "play.circle", description: Text("A book you listen to shows up here."))
                            }
                        }
                        .navigationTitle("Continue Listening")
                        .toolbar { refresh(.books) }
                }
            case .list(.books):
                stack {
                    BooksWall(tools: tools, navigation: navigation, chosen: nil) {} buttons: {}
                        .navigationTitle(library.current?.name ?? "Library")
                        .toolbar(removing: library.libraries.count > 1 ? .title : nil)
                        .toolbar { booksToolbar }
                }
            case .list(let page):
                stack {
                    LibraryListPage(page: page, tools: tools, navigation: navigation, chosen: nil)
                        .navigationTitle(page.title)
                        .toolbar {
                            if ![.upNext, .downloads, .bookmarks].contains(page) { LayoutButton(layout: Bindable(navigation.layouts)[page]) }
                            refresh(page)
                        }
                }
            case .profile: ProfileTab(library: library, player: player, client: client, navigation: navigation, openPlayer: openPlayer)
            case .users: NavigationStack { UsersView(model: UsersModel(api: client, myID: app.credentials?.userID ?? "")) }
            }
        }
    }

    /// A page of the library, and what is opened on top of it.
    private func stack(@ViewBuilder page: () -> some View) -> some View {
        NavigationStack(path: $navigation.libraryPath) {
            page()
                .safeAreaInset(edge: .top, spacing: 0) { notice }
                .navigationDestination(for: LibraryStop.self) { LibraryStopPage(stop: $0, tools: tools, path: $navigation.libraryPath, openPlayer: openPlayer) }
        }
        .id(navigation.sidebarRow)
    }

    private var tools: LibraryTools {
        LibraryTools(library: library, browse: browse, player: player, client: client) { navigation.libraryPath.append($0) }
    }

    @ToolbarContentBuilder private var booksToolbar: some ToolbarContent {
        if library.libraries.count > 1 {
            ToolbarItem(placement: .navigation) {
                LibraryMenu(library: library, navigation: navigation) { Text(library.current?.name ?? "Library").font(.headline) }
            }
            // Without a title nothing else keeps the buttons at the end.
            ToolbarSpacer(.flexible)
        }
        ToolbarItemGroup {
            LayoutButton(layout: Bindable(navigation.layouts)[.books])
            Menu("Filter and Sort", systemImage: "line.3.horizontal.decrease") { FilterChoices(library: library) }
            refresh(.books)
        }
    }

    private func refresh(_ page: BookLayouts.Screen) -> some View {
        Button("Refresh", systemImage: "arrow.clockwise") {
            Task {
                await library.load()
                switch page {
                case .lists: await browse.loadLists()
                case .ebooks: await browse.loadEbooks()
                case .bookmarks: await browse.loadBookmarks()
                default: break
                }
            }
        }
        .keyboardShortcut("r")
    }

    /// Why the books below are not the whole story, in the words the phone uses.
    @ViewBuilder private var notice: some View {
        if !browse.books.isEmpty {
            if app.signInNeeded {
                MacNotice(message: ABSError.signedOut.message, symbol: "person.crop.circle.badge.exclamationmark",
                          action: "Sign In") { app.isAskingToSignIn = true }
            } else if let error = library.error {
                MacNotice(message: error.message, symbol: "wifi.exclamationmark", action: "Try Again") {
                    Task { await library.load() }
                }
            }
        }
    }
}

/// Nothing is drawn again for it.
private final class KeptWidth { var width: CGFloat = 220 }

/// Every list with how many there are in it, then who is signed in.
private struct MacSidebar: View {
    @Bindable var navigation: Navigation
    @Environment(AppModel.self) private var app
    @State private var asksToSignOut = false

    var body: some View {
        List(selection: $navigation.sidebarRow) {
            Section("Library") {
                // Until what is being heard stands above the books.
                Label("Continue Listening", systemImage: "play.circle").tag(SidebarPage.started)
                row(.books, "All Books")
                ForEach(ListLayout.sidebar, id: \.self) { row($0, $0.title) }
            }
            Section("You") {
                Label("Profile", systemImage: "person.crop.circle").tag(SidebarPage.profile)
                if app.credentials?.isAdmin == true {
                    Label("Users", systemImage: "person.2").tag(SidebarPage.users)
                }
            }
        }
        .safeAreaBar(edge: .bottom) { account }
        .scrollEdgeEffectStyle(.hard, for: .bottom)
    }

    private func row(_ list: BookLayouts.Screen, _ title: String) -> some View {
        Label(title, systemImage: list.symbol).badge(list.count(in: app).map { Text("\($0)") }).tag(SidebarPage.list(list))
    }

    private var account: some View {
        HStack {
            Image(systemName: "person.crop.circle").accessibilityHidden(true)
            Text(app.credentials?.username ?? "").lineLimit(1)
            Spacer()
            if app.signInNeeded {
                Button("Sign In") { app.isAskingToSignIn = true }.buttonStyle(.borderless)
            }
            Button("Sign Out") { asksToSignOut = true }
                .buttonStyle(.borderless)
                .signOutQuestion(isPresented: $asksToSignOut)
        }
        .font(.callout)
        .padding(12)
    }
}

/// A line above the books, with what to do about it.
struct MacNotice: View {
    let message: String
    let symbol: String
    let action: String
    let run: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(message, systemImage: symbol)
                Spacer()
                Button(action, action: run)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            Divider()
        }
        .background(.bar)
    }
}

/// The player along the bottom of the window: the cover with the book and its chapter, which opens the whole player,
/// the buttons over the chapter's slider, then speed, and the sleep timer, lists and AirPlay. What else there is, is under More.
struct MacPlayerBar: View {
    let player: Player
    let client: ABSClient
    let open: () -> Void
    @State private var panel: PlayerPanel?
    @State private var bookmarks: BookmarksModel?
    /// Whether the sound goes to another output.
    @State private var isElsewhere = false

    var body: some View {
        HStack(spacing: 20) {
            about.frame(minWidth: 180, maxWidth: 300, alignment: .leading)
            VStack(spacing: 4) {
                transport
                ChapterSlider(player: player, isInBar: true)
            }
            .frame(minWidth: 280, maxWidth: 560)
            .frame(maxWidth: .infinity)
            options.fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .followsRoute($isElsewhere)
        .task(id: player.session?.libraryItemId) {
            guard let id = player.session?.libraryItemId else { return }
            let model = BookmarksModel(bookID: id, api: client)
            bookmarks = model
            await model.load()
        }
    }

    private var about: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                if let id = player.session?.libraryItemId { CoverView(bookID: id, client: client, size: 56) }
                MacBarWords(player: player)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Open Now Playing")
        .help("Open Now Playing")
    }

    private var transport: some View {
        HStack(spacing: 18) {
            Button("Previous Chapter", systemImage: "backward.end.fill") { player.previousChapter() }
                .disabled(player.chapters.isEmpty)
            SkipButton(player: player, isForward: false)
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill") {
                Task { await player.toggle() }
            }
            .font(.system(size: 30))
            SkipButton(player: player, isForward: true)
            Button("Next Chapter", systemImage: "forward.end.fill") { player.nextChapter() }
                .disabled(player.chapters.isEmpty)
        }
        .labelStyle(.iconOnly)
        .tintedButtons()
        .font(.title3)
    }

    private var options: some View {
        HStack(spacing: 16) {
            SpeedMenu(player: player).plainMenu().foregroundStyle(tint(of: .speed))
            SleepButton(player: player, hasWords: false) { panel = .sleep }
                .foregroundStyle(tint(of: .sleep))
                .popover(item: shown(.sleep), content: list)
            ForEach([StripPart.chapters, .upNext], id: \.self) { part in
                if let kind = part.panel {
                    Button(kind.title, systemImage: kind.symbol) { panel = kind }
                        .foregroundStyle(tint(of: part))
                        .popover(item: shown(kind), content: list)
                }
            }
            AirPlayButton().foregroundStyle(tint(of: .airPlay))
            MoreMenu(player: player, client: client, bookmarks: bookmarks, panel: $panel)
                .popover(item: shown(.details, .bookmarks, .history), content: list)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.title3)
    }

    /// As in the strip of the whole player.
    private func tint(of part: StripPart) -> AnyShapeStyle {
        part.isOn(speed: player.speed, boost: player.hasVoiceBoost, sleep: player.sleep, isElsewhere: isElsewhere, open: panel)
            ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)
    }

    /// The open panel where it is one of these, which its button has.
    private func shown(_ kinds: PlayerPanel...) -> Binding<PlayerPanel?> {
        Binding { panel.flatMap { kinds.contains($0) ? $0 : nil } } set: { panel = $0 }
    }

    private func list(_ panel: PlayerPanel) -> some View {
        PanelView(panel: panel, player: player, client: client, bookmarks: bookmarks) { self.panel = nil }
            .frame(width: 360, height: 420)
    }
}

/// What plays and how far it is. A view of its own: it follows the place.
private struct MacBarWords: View {
    let player: Player

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(player.session?.displayTitle ?? "").font(.headline)
            Group {
                Text(player.chapter?.title ?? player.session?.displayAuthor ?? "")
                Text(DurationText.heardAndLeft(duration: player.duration, place: player.elapsed, speed: player.speed)).monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }
}
