import SwiftUI
import UnfoldKit

/// What the sidebar picks.
enum MacSection: Hashable {
    case continueListening, all, downloaded, profile, users
}

/// The Mac window: a sidebar, a grid of covers, the book page, and the player bar along the bottom.
struct MacLibraryView: View {
    @Environment(AppModel.self) private var app
    @Bindable var library: LibraryModel
    let player: Player
    let client: ABSClient
    @State private var section: MacSection? = .all
    @State private var path: [String] = []
    @State private var profilePath: [ProfileStop] = []
    @State private var recentStrip = StripPlace()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Below the whole split view: a page opened in one of its columns takes that column over.
        VStack(spacing: 0) {
            columns
            PlayerNotice()
            if player.session != nil {
                Divider()
                if player.movedFrom != nil {
                    MovedNotice(player: player).padding(6).frame(maxWidth: .infinity).background(.bar)
                }
                MacPlayerBar(player: player, client: client)
            }
        }
        .environment(\.openFile) { openWindow(value: $0) }
        .onChange(of: section) { path = [] }
        .task {
            await library.load()
            await app.sendOfflineListening()
        }
    }

    private var columns: some View {
        NavigationSplitView {
            List(selection: $section) {
                Section("Library") {
                    Label("Continue Listening", systemImage: "play.circle").tag(MacSection.continueListening)
                    Label("All Books", systemImage: "books.vertical").tag(MacSection.all)
                    Label("Downloads", systemImage: "arrow.down.circle").tag(MacSection.downloaded)
                }
                Section("You") {
                    Label("Profile", systemImage: "person.crop.circle").tag(MacSection.profile)
                    if app.credentials?.isAdmin == true {
                        Label("Users", systemImage: "person.2").tag(MacSection.users)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220)
            .safeAreaInset(edge: .bottom) { account }
        } detail: {
            content
        }
    }

    @ViewBuilder private var content: some View {
        switch section ?? .all {
        case .profile:
            if let stats = app.stats {
                NavigationStack(path: $profilePath) {
                    ProfileView(client: client, library: library, model: stats, strip: recentStrip) { profilePath.append($0) }
                        .navigationTitle("Profile")
                        .navigationDestination(for: ProfileStop.self) { stop in
                            switch stop {
                            case .book(let id): BookView(bookID: id, player: player, client: client) {}.navigationTitle(bookTitle(id))
                            case .stats: StatsView(client: client, library: library, model: stats) { profilePath.append(.book($0)) }
                            case .finishedBooks: FinishedBooksPage(client: client, library: library, model: stats) { profilePath.append(.book($0)) }
                            }
                        }
                }
            }
        case .users:
            NavigationStack { UsersView(model: UsersModel(api: client, myID: app.credentials?.userID ?? "")) }
        case .continueListening, .all, .downloaded:
            NavigationStack(path: $path) {
                MacBookGrid(books: books, library: library, client: client) { path.append($0) }
                    .safeAreaInset(edge: .top, spacing: 0) { notice }
                    .navigationTitle(title)
                    .navigationDestination(for: String.self) { id in
                        BookView(bookID: id, player: player, client: client) {}
                            .navigationTitle(bookTitle(id))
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
        case .downloaded: "Downloads"
        default: library.current?.name ?? "Library"
        }
    }

    private func bookTitle(_ id: String) -> String {
        library.books.first { $0.id == id }?.title ?? app.downloads.downloaded.first { $0.id == id }?.title ?? title
    }

    /// Why the books below are not the whole story, in the words the phone uses.
    @ViewBuilder private var notice: some View {
        if !library.books.isEmpty || !app.downloads.downloaded.isEmpty {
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
                    ContentUnavailableView("No Books Yet", systemImage: "books.vertical")
                }
            }
        }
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
