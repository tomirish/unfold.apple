import SwiftUI
import UnfoldKit

/// What the sidebar picks.
enum MacSection: Hashable {
    case continueListening, all, downloaded, stats, users
}

/// The Mac window: a sidebar, a grid of covers, the book page, and the player bar along the bottom.
struct MacLibraryView: View {
    @Environment(AppModel.self) private var app
    @Bindable var library: LibraryModel
    let player: Player
    let client: ABSClient
    @State private var section: MacSection? = .all
    @State private var path: [String] = []

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Section("Library") {
                    Label("Continue Listening", systemImage: "play.circle").tag(MacSection.continueListening)
                    Label("All Books", systemImage: "books.vertical").tag(MacSection.all)
                    Label("Downloaded", systemImage: "arrow.down.circle").tag(MacSection.downloaded)
                }
                Section("You") {
                    Label("Listening Stats", systemImage: "chart.bar").tag(MacSection.stats)
                    if app.credentials?.isAdmin == true {
                        Label("Users", systemImage: "person.2").tag(MacSection.users)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220)
            .safeAreaInset(edge: .bottom) { account }
        } detail: {
            content
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if player.session != nil {
                        VStack(spacing: 0) {
                            if player.movedFrom != nil {
                                MovedNotice(player: player).padding(6).frame(maxWidth: .infinity).background(.bar)
                            }
                            MacPlayerBar(player: player, client: client)
                        }
                    }
                }
        }
        .onChange(of: section) { path = [] }
        .task {
            library.downloadedIDs = Set(app.downloads.downloaded.map(\.id))
            await library.load()
            await app.sendOfflineListening()
        }
        .onChange(of: app.downloads.downloaded) { _, now in library.downloadedIDs = Set(now.map(\.id)) }
    }

    @ViewBuilder private var content: some View {
        switch section ?? .all {
        case .stats:
            NavigationStack { StatsView(api: client) }
        case .users:
            NavigationStack { UsersView(model: UsersModel(api: client, myID: app.credentials?.userID ?? "")) }
        case .continueListening, .all, .downloaded:
            NavigationStack(path: $path) {
                MacBookGrid(books: books, library: library, client: client) { path.append($0) }
                    .navigationTitle(title)
                    .navigationDestination(for: String.self) { id in
                        BookView(bookID: id, player: player, client: client) {}
                    }
                    .searchable(text: $library.search)
                    .toolbar {
                        Menu("Filter and Sort", systemImage: "line.3.horizontal.decrease.circle") {
                            Picker("Show", selection: $library.filter) {
                                ForEach(ProgressFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            Picker("Sort By", selection: $library.sort) {
                                ForEach(BookSort.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                        }
                        Button("Refresh", systemImage: "arrow.clockwise") { Task { await library.load() } }
                            .keyboardShortcut("r")
                    }
            }
        }
    }

    private var title: String {
        switch section ?? .all {
        case .continueListening: "Continue Listening"
        case .downloaded: "Downloaded"
        default: library.current?.name ?? "Library"
        }
    }

    private var books: [BookSummary] {
        switch section ?? .all {
        case .continueListening: library.continueListening
        case .downloaded:
            library.books.isEmpty ? app.downloads.downloaded.map(\.summary)
                                  : library.shown.filter { library.downloadedIDs.contains($0.id) }
        default: library.couldNotLoad && !app.downloads.downloaded.isEmpty ? app.downloads.downloaded.map(\.summary) : library.shown
        }
    }

    private var account: some View {
        HStack {
            Image(systemName: "person.crop.circle").accessibilityHidden(true)
            Text(app.credentials?.username ?? "").lineLimit(1)
            Spacer()
            if app.signInNeeded {
                Button("Sign In") { app.isAskingToSignIn = true }.buttonStyle(.borderless)
            }
            Button("Sign Out") { Task { await app.signOut() } }
                .buttonStyle(.borderless)
        }
        .font(.callout)
        .padding(12)
    }
}

/// Covers in a grid, each with its title and what is left.
struct MacBookGrid: View {
    let books: [BookSummary]
    let library: LibraryModel
    let client: ABSClient
    let open: (String) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 22, alignment: .top)], spacing: 26) {
                ForEach(books) { book in
                    Button { open(book.id) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            CoverView(bookID: book.id, client: client, size: 160)
                                .shadow(radius: 6, y: 3)
                            Text(book.title).font(.headline).lineLimit(2)
                            Text(library.leftText(for: book)).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(width: 160, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(book.title), \(book.author)")
                }
            }
            .padding(24)
        }
        .overlay {
            if books.isEmpty {
                if library.isLoading {
                    ProgressView()
                } else if let error = library.error, library.books.isEmpty {
                    ContentUnavailableView("Can't Load Books", systemImage: "wifi.exclamationmark", description: Text(error.message))
                } else {
                    ContentUnavailableView("No Books Here", systemImage: "books.vertical")
                }
            }
        }
    }
}

/// The player along the bottom of the window: cover, title and chapter, transport, scrubber,
/// speed, sleep timer, and Details, Chapters and Bookmarks in popovers.
struct MacPlayerBar: View {
    let player: Player
    let client: ABSClient
    @State private var scrubbing: Double?
    @State private var panel: PlayerPanel?
    @State private var bookmarks: BookmarksModel?

    var body: some View {
        HStack(spacing: 16) {
            if let id = player.session?.libraryItemId { CoverView(bookID: id, client: client, size: 52) }
            VStack(alignment: .leading, spacing: 2) {
                Text(player.session?.displayTitle ?? "").font(.headline).lineLimit(1)
                Text(player.chapter?.title ?? player.session?.displayAuthor ?? "")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 200, alignment: .leading)
            HStack(spacing: 14) {
                Button("Previous Chapter", systemImage: "backward.end.fill") { player.previousChapter() }
                    .disabled(player.chapters.isEmpty)
                Button("Back 15 Seconds", systemImage: "gobackward.15") { player.skip(by: -15) }
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill") {
                    Task { await player.toggle() }
                }
                .font(.system(size: 30))
                Button("Forward 30 Seconds", systemImage: "goforward.30") { player.skip(by: 30) }
                Button("Next Chapter", systemImage: "forward.end.fill") { player.nextChapter() }
                    .disabled(player.chapters.isEmpty)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title3)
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
                    Text(DurationText.length(player.remainingAtSpeed) + " left")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .frame(minWidth: 160)
            SpeedMenu(player: player).fixedSize()
            SleepMenu(player: player).fixedSize()
            HStack(spacing: 6) {
                ForEach(PlayerPanel.allCases) { kind in
                    Button(kind.title, systemImage: kind.symbol) { panel = kind }
                        .labelStyle(.iconOnly)
                        .popover(item: Binding(get: { panel == kind ? kind : nil }, set: { panel = $0 })) { shown in
                            PanelView(panel: shown, player: player, client: client, bookmarks: bookmarks)
                                .frame(width: 360, height: 420)
                        }
                }
            }
            .buttonStyle(.borderless)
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
}
