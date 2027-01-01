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
    @State private var navigation = Navigation()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Below the whole split view: a page opened in one of its columns takes that column over.
        VStack(spacing: 0) {
            NavigationSplitView {
                MacSidebar(navigation: navigation)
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
                MacPlayerBar(player: player, client: client)
            }
        }
        .environment(navigation)
        .environment(\.openFile) { openWindow(value: $0) }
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
            case .profile: ProfileTab(library: library, player: player, client: client, navigation: navigation) {}
            case .users: NavigationStack { UsersView(model: UsersModel(api: client, myID: app.credentials?.userID ?? "")) }
            }
        }
    }

    /// A page of the library, and what is opened on top of it.
    private func stack(@ViewBuilder page: () -> some View) -> some View {
        NavigationStack(path: $navigation.libraryPath) {
            page()
                .safeAreaInset(edge: .top, spacing: 0) { notice }
                .navigationDestination(for: LibraryStop.self) { LibraryStopPage(stop: $0, tools: tools, path: $navigation.libraryPath) {} }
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
        .navigationSplitViewColumnWidth(min: 190, ideal: 220)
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

/// The player along the bottom of the window: cover, title and chapter, transport, scrubber,
/// speed, sleep timer, and Details, Chapters and Bookmarks in popovers. In a narrow window the
/// scrubber and what follows it get a line of their own.
struct MacPlayerBar: View {
    let player: Player
    let client: ABSClient
    @State private var scrubbing: Double?
    @State private var panel: PlayerPanel?
    @State private var bookmarks: BookmarksModel?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                cover
                title.frame(width: 200, alignment: .leading)
                transport
                scrubber.frame(minWidth: 160, idealWidth: 160)
                options
            }
            VStack(spacing: 8) {
                HStack(spacing: 16) {
                    cover
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    transport
                }
                HStack(spacing: 16) {
                    scrubber
                    options
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .task(id: player.session?.libraryItemId) {
            guard let id = player.session?.libraryItemId else { return }
            let model = BookmarksModel(bookID: id, api: client)
            bookmarks = model
            await model.load()
        }
    }

    @ViewBuilder private var cover: some View {
        if let id = player.session?.libraryItemId { CoverView(bookID: id, client: client, size: 52) }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(player.session?.displayTitle ?? "").font(.headline).lineLimit(1)
            Text(player.chapter?.title ?? player.session?.displayAuthor ?? "")
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var transport: some View {
        HStack(spacing: 14) {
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
        .buttonStyle(.borderless)
        .font(.title3)
    }

    private var scrubber: some View {
        VStack(spacing: 2) {
            Slider(value: Binding(get: { scrubbing ?? player.elapsed }, set: { scrubbing = $0 }),
                   in: 0...max(player.duration, 1)) { editing in
                if !editing, let target = scrubbing {
                    player.seek(to: target)
                    scrubbing = nil
                }
            }
            .accessibilityLabel("Position")
            HStack {
                Text(DurationText.clock(scrubbing ?? player.elapsed))
                Spacer()
                Text(DurationText.heardAndLeft(duration: player.duration, place: player.elapsed, speed: player.speed))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var options: some View {
        HStack(spacing: 16) {
            SpeedMenu(player: player).fixedSize()
            SleepMenu(player: player).fixedSize()
            HStack(spacing: 6) {
                PDFButton(player: player).labelStyle(.iconOnly).fixedSize()
                ForEach(PlayerPanel.allCases.filter { $0 != .sleep }) { kind in
                    Button(kind.title, systemImage: kind.symbol) { panel = kind }
                        .labelStyle(.iconOnly)
                        .popover(item: Binding(get: { panel == kind ? kind : nil }, set: { panel = $0 })) { shown in
                            PanelView(panel: shown, player: player, client: client, bookmarks: bookmarks) { panel = nil }
                                .frame(width: 360, height: 420)
                        }
                }
            }
            .buttonStyle(.borderless)
        }
    }
}

/// The sleep timer as a menu, in the words of the phone's panel.
private struct SleepMenu: View {
    let player: Player

    var body: some View {
        Menu {
            if player.secondsToSleep != nil {
                Button("Add 5 Minutes") { player.addSleepTime() }
                Button("Turn Off") { player.setSleep(.off) }
            }
            Section("Time") {
                ForEach(SleepRules.minutes, id: \.self) { minutes in
                    Button("\(minutes) min") { player.sleep(inMinutes: minutes) }
                }
            }
            if !player.chapterEnds().isEmpty {
                Section("End of a Chapter") {
                    ForEach(player.chapterEnds()) { end in
                        Button(SleepPanel.name(of: end)) { player.sleep(atEndOf: end.count) }
                    }
                }
            }
        } label: {
            Label(player.secondsToSleep.map(DurationText.clock) ?? "Sleep", systemImage: player.sleep == .off ? "moon" : "moon.fill")
                .font(.subheadline)
        }
        .accessibilityLabel("Sleep Timer")
    }
}
