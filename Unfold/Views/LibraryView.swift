import SwiftUI
import UnfoldKit

/// The main screen. Folded, one column that pushes the book; unfolded on the Duo, the library and
/// the book side by side.
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @Bindable var library: LibraryModel
    let player: Player
    let client: ABSClient
    @Environment(\.horizontalSizeClass) private var width
    @State private var selection: String?
    @State private var showAccount = false
    @State private var nowPlaying: NowPlayingRequest?
    @State private var playerInSidebar = false
    @Namespace private var playerZoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if width == .regular, playerInSidebar, player.session != nil {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        PlayerSidebar(player: player, client: client, close: { playerInSidebar = false }) { panel in
                            nowPlaying = NowPlayingRequest(panel: panel)
                        }
                        .frame(width: geometry.size.width / 2)
                        Divider()
                        split.environment(\.horizontalSizeClass, .compact)
                    }
                }
            } else {
                split.safeAreaInset(edge: .bottom) {
                    if player.session != nil {
                        MiniPlayerBar(player: player, client: client) { nowPlaying = NowPlayingRequest(panel: nil) }
                            .matchedTransitionSource(id: "player", in: playerZoom)
                    }
                }
            }
        }
        .fullScreenCover(item: $nowPlaying) { request in
            NowPlayingView(player: player, client: client, panel: request.panel) { playerInSidebar = true }
                .navigationTransition(.zoom(sourceID: "player", in: playerZoom))
        }
        .animation(reduceMotion ? nil : .smooth, value: playerInSidebar)
        .animation(reduceMotion ? nil : .smooth, value: width)
        .sheet(isPresented: $showAccount) {
            AccountView()
        }
        .task {
            library.downloadedIDs = Set(app.downloads.downloaded.map(\.id))
            await library.load()
            await app.sendOfflineListening()
        }
        .onChange(of: app.downloads.downloaded) { _, now in library.downloadedIDs = Set(now.map(\.id)) }
    }

    private var split: some View {
        NavigationSplitView {
            List(selection: $selection) {
                if app.signInNeeded, !library.books.isEmpty || showsDownloads {
                    NoticeSection(message: ABSError.signedOut.message, symbol: "person.crop.circle.badge.exclamationmark",
                                  action: "Sign In") { app.isAskingToSignIn = true }
                } else if let error = library.error, !library.books.isEmpty || showsDownloads {
                    NoticeSection(message: error.message, symbol: "wifi.exclamationmark", action: "Try Again") {
                        Task { await library.load() }
                    }
                }
                if library.search.isEmpty, !library.continueListening.isEmpty {
                    Section("Continue Listening") {
                        ForEach(library.continueListening) { book in
                            BookRow(book: book, detail: library.leftText(for: book), client: client,
                                    downloaded: library.downloadedIDs.contains(book.id))
                                .tag(book.id)
                        }
                    }
                }
                Section(showsDownloads ? "Downloaded" : "All Books") {
                    ForEach(rows) { book in
                        BookRow(book: book, detail: "\(book.author) · \(DurationText.length(book.duration))", client: client,
                                downloaded: library.downloadedIDs.contains(book.id))
                            .tag(book.id)
                    }
                }
            }
            .navigationTitle(library.current?.name ?? "Library")
            .toolbarTitleMenu {
                ForEach(library.libraries) { choice in
                    Button(choice.name) { Task { await library.choose(choice) } }
                }
            }
            .searchable(text: $library.search, placement: .navigationBarDrawer(displayMode: .always))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Filter and Sort", systemImage: library.filter == .all ? "line.3.horizontal.decrease.circle"
                                                                                : "line.3.horizontal.decrease.circle.fill") {
                        Picker("Show", selection: $library.filter) {
                            ForEach(ProgressFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Picker("Sort By", selection: $library.sort) {
                            ForEach(BookSort.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Account", systemImage: accountSymbol) { showAccount = true }
                }
            }
            .overlay {
                if !library.search.isEmpty, rows.isEmpty, showsDownloads || !library.books.isEmpty {
                    ContentUnavailableView.search(text: library.search)
                } else if showsDownloads {
                    EmptyView()
                } else if library.shown.isEmpty, !library.books.isEmpty {
                    ContentUnavailableView("No \(library.filter.title) Books", systemImage: "line.3.horizontal.decrease.circle")
                } else if library.books.isEmpty, library.isLoading {
                    ProgressView("Loading your library")
                } else if library.books.isEmpty {
                    if let error = library.error {
                        ContentUnavailableView {
                            Label("Can't Load Books", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(error.message)
                        } actions: {
                            Group {
                                if app.signInNeeded {
                                    Button("Sign In") { app.isAskingToSignIn = true }
                                } else {
                                    Button("Try Again") { Task { await library.load() } }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .foregroundStyle(Color("OnAccent"))
                        }
                    } else {
                        ContentUnavailableView("No Books Yet", systemImage: "books.vertical",
                                               description: Text("Books added to this library on your server show up here."))
                    }
                }
            }
            .refreshable { await library.load() }
        } detail: {
            if let selection {
                BookView(bookID: selection, player: player, client: client) {
                    if !playerInSidebar { nowPlaying = NowPlayingRequest(panel: nil) }
                }
                .id(selection)
            } else if !library.continueListening.isEmpty {
                ContinueShelf(library: library, player: player, client: client) { id in selection = id }
            } else {
                ContentUnavailableView("Choose a Book", systemImage: "book")
            }
        }
    }

    /// When the library can't load, the books on the phone stand in for it.
    private var showsDownloads: Bool {
        library.couldNotLoad && !app.downloads.downloaded.isEmpty
    }

    private var rows: [BookSummary] {
        showsDownloads ? library.matching(app.downloads.downloaded.map(\.summary)) : library.shown
    }

    /// The person's initial as a system symbol, as the house style asks.
    private var accountSymbol: String {
        let first = app.credentials?.username.lowercased().first
        if let first, first.isLetter, first.isASCII { return "\(first).circle.fill" }
        return "person.crop.circle"
    }
}

/// Why the list below is not the whole story, with what to do about it.
struct NoticeSection: View {
    let message: String
    let symbol: String
    let action: String
    let run: () -> Void

    var body: some View {
        Section {
            Label(message, systemImage: symbol).font(.subheadline)
            Button(action, action: run).foregroundStyle(.tint)
        }
    }
}

/// Opens Now Playing, optionally on one of its panels.
struct NowPlayingRequest: Identifiable {
    let id = UUID()
    let panel: PlayerPanel?
}

/// The Spotify-style sidebar player: the player in the left half, the library in the right.
struct PlayerSidebar: View {
    let player: Player
    let client: ABSClient
    let close: () -> Void
    let open: (PlayerPanel?) -> Void
    @State private var bookmarks: BookmarksModel?
    @State private var panel: PlayerPanel?

    var body: some View {
        ScrollView {
            HStack {
                Button("Hide Player", systemImage: "xmark", action: close)
                Spacer()
                RoutePicker(tint: Color("AccentColor")).frame(width: 44, height: 44)
                Button("Expand Player", systemImage: "arrow.up.left.and.arrow.down.right") { open(nil) }
            }
            .labelStyle(.iconOnly)
            .padding([.horizontal, .top])
            if let id = player.session?.libraryItemId { CoverView(bookID: id, client: client, size: 180) }
            PlayerControls(player: player, client: client, bookmarks: bookmarks, panel: $panel, compact: true)
        }
        .background(.bar)
        .onChange(of: panel) { _, chosen in
            if let chosen {
                open(chosen)
                panel = nil
            }
        }
        .task(id: player.session?.libraryItemId) {
            guard let id = player.session?.libraryItemId else { return }
            let model = BookmarksModel(bookID: id, api: client)
            bookmarks = model
            await model.load()
        }
    }
}

struct BookRow: View {
    let book: BookSummary
    let detail: String
    let client: ABSClient
    var downloaded = false

    var body: some View {
        HStack(spacing: 12) {
            CoverView(bookID: book.id, client: client, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            if downloaded {
                Spacer()
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.secondary).accessibilityLabel("Downloaded")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The right pane before a book is chosen, unfolded: the books in progress as big covers, with
/// how much is left and a play button on each.
struct ContinueShelf: View {
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    let open: (String) -> Void
    @ScaledMetric(relativeTo: .body) private var cover: CGFloat = 180

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Continue Listening").font(.title2.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: cover), spacing: 20, alignment: .top)], spacing: 24) {
                    ForEach(library.continueListening) { book in
                        VStack(alignment: .leading, spacing: 6) {
                            Button { open(book.id) } label: {
                                CoverView(bookID: book.id, client: client, size: cover)
                                    .shadow(radius: 8, y: 4)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(book.title)
                            .accessibilityHint("Shows the book")
                            Text(book.title).font(.headline).lineLimit(2)
                            HStack {
                                Text(library.leftText(for: book)).font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                                Button("Play \(book.title)", systemImage: "play.circle.fill") {
                                    Task { await player.play(book.id) }
                                }
                                .labelStyle(.iconOnly)
                                .font(.title2)
                            }
                        }
                        .frame(width: cover)
                    }
                }
            }
            .padding(24)
        }
    }
}
