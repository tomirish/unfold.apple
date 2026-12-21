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
                    }
                }
            }
        }
        .sheet(item: $nowPlaying) { request in
            NowPlayingView(player: player, client: client, panel: request.panel) { playerInSidebar = true }
        }
        .sheet(isPresented: $showAccount) {
            AccountView()
        }
        .task {
            library.downloadedIDs = Set(app.downloads.downloaded.map(\.id))
            await library.load()
            await app.sendOfflineListening()
        }
        .onChange(of: app.downloads.downloaded) { _, now in library.downloadedIDs = Set(now.map(\.id)) }
        .onChange(of: library.error) { _, error in
            if error == .signedOut { Task { await app.signOut() } }
        }
    }

    private var split: some View {
        NavigationSplitView {
            List(selection: $selection) {
                if library.search.isEmpty, !library.continueListening.isEmpty {
                    Section("Continue Listening") {
                        ForEach(library.continueListening) { book in
                            BookRow(book: book, detail: library.leftText(for: book), client: client,
                                    downloaded: library.downloadedIDs.contains(book.id))
                                .tag(book.id)
                        }
                    }
                }
                Section(isOffline ? "Downloaded" : "All Books") {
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
                if isOffline {
                    EmptyView()
                } else if library.shown.isEmpty, !library.books.isEmpty, library.search.isEmpty {
                    ContentUnavailableView("No \(library.filter.title) Books", systemImage: "line.3.horizontal.decrease.circle")
                } else if library.books.isEmpty, !library.isLoading {
                    if let error = library.error {
                        ContentUnavailableView("Can't Load Books", systemImage: "wifi.exclamationmark", description: Text(error.message))
                    } else {
                        ContentUnavailableView("No Books Yet", systemImage: "books.vertical")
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
            } else {
                ContentUnavailableView("Choose a Book", systemImage: "book")
            }
        }
    }

    /// With no connection, the books on the phone stand in for the library.
    private var isOffline: Bool {
        library.books.isEmpty && library.error == .offline && !app.downloads.downloaded.isEmpty
    }

    private var rows: [BookSummary] {
        isOffline ? app.downloads.downloaded.map(\.summary) : library.shown
    }

    /// The person's initial as a system symbol, as the house style asks.
    private var accountSymbol: String {
        let first = app.credentials?.username.lowercased().first
        if let first, first.isLetter, first.isASCII { return "\(first).circle.fill" }
        return "person.crop.circle"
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
                Button("Expand Player", systemImage: "arrow.up.left.and.arrow.down.right") { open(nil) }
            }
            .labelStyle(.iconOnly)
            .padding([.horizontal, .top])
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
