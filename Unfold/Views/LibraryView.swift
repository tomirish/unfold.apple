import SwiftUI
import UnfoldKit

/// Every book, with filter, sort and the library switcher. In a narrow window the list pushes the
/// book; in a wide one, lying or upright, the two are side by side. The system's split view hides the
/// list upright. The list is the same one in both, so folding keeps how far it was scrolled.
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @Bindable var library: LibraryModel
    let player: Player
    let client: ABSClient
    @Binding var selection: String?
    /// Room for the book beside the list.
    let isWide: Bool
    let openPlayer: () -> Void

    /// The pushed book, in a narrow window.
    private var path: Binding<[String]> {
        Binding(get: { isWide ? [] : selection.map { [$0] } ?? [] }, set: { if !isWide { selection = $0.last } })
    }

    var body: some View {
        let _ = Redraws.count("LibraryView")
        GeometryReader { space in
            HStack(spacing: 0) {
                NavigationStack(path: path) {
                    list.navigationDestination(for: String.self) { page($0) }
                }
                .frame(width: isWide ? min(400, space.size.width * 0.45) : space.size.width)
                if isWide {
                    Divider().ignoresSafeArea()
                    NavigationStack {
                        if let selection {
                            page(selection)
                        } else if !library.continueListening.isEmpty {
                            ContinueShelf(library: library, player: player, client: client) { id in selection = id }
                        } else {
                            ContentUnavailableView("Choose a Book", systemImage: "book")
                        }
                    }
                }
            }
        }
    }

    private func page(_ bookID: String) -> some View {
        BookView(bookID: bookID, player: player, client: client, openPlayer: openPlayer).id(bookID)
    }

    private var list: some View {
        List(selection: $selection) {
            if let notice = LibraryNotice(app: app, library: library) { NoticeSection(notice: notice) }
            Section(showsDownloads ? "Downloaded" : "All Books") {
                ForEach(rows) { book in
                    BookRow(book: book, detail: "\(book.author) · \(DurationText.length(book.duration))", client: client,
                            downloaded: library.downloadedIDs.contains(book.id))
                        .tag(book.id)
                }
            }
        }
        // The system keeps the room of the menu at the side free in every list, this one in the middle too.
        .ignoresSafeArea(isWide ? .container : [], edges: .trailing)
        .navigationTitle(library.current?.name ?? "Library")
        .toolbarTitleMenu {
            ForEach(library.libraries) { choice in
                Button(choice.name) { Task { await library.choose(choice) } }
            }
        }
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
        }
        .overlay {
            if library.shown.isEmpty, !library.books.isEmpty {
                ContentUnavailableView("No \(library.filter.title) Books", systemImage: "line.3.horizontal.decrease.circle")
            } else {
                LibraryEmpty(library: library)
            }
        }
        .refreshable { await library.load() }
    }

    /// When the library can't load, the books on the phone stand in for it.
    private var showsDownloads: Bool { library.standsIn(for: app.downloads.downloaded) }

    private var rows: [BookSummary] {
        showsDownloads ? app.downloads.downloaded.map(\.summary) : library.shown
    }
}

/// Why the books below are not the whole story, with what to do about it. Nil when they are, and
/// when there are none: then `LibraryEmpty` says it.
@MainActor
struct LibraryNotice {
    let message: String
    let symbol: String
    let action: String
    let run: () -> Void

    init?(app: AppModel, library: LibraryModel) {
        guard !library.books.isEmpty || library.standsIn(for: app.downloads.downloaded) else { return nil }
        if app.signInNeeded {
            message = ABSError.signedOut.message
            symbol = "person.crop.circle.badge.exclamationmark"
            action = "Sign In"
            run = { app.isAskingToSignIn = true }
        } else if let error = library.error {
            message = error.message
            symbol = "wifi.exclamationmark"
            action = "Try Again"
            run = { Task { await library.load() } }
        } else {
            return nil
        }
    }
}

/// The notice in a list.
struct NoticeSection: View {
    let notice: LibraryNotice

    var body: some View {
        Section {
            Label(notice.message, systemImage: notice.symbol).font(.subheadline)
            Button(notice.action, action: notice.run).foregroundStyle(.tint)
        }
    }
}

/// The notice above shelves of covers.
struct NoticeBox: View {
    let notice: LibraryNotice

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(notice.message, systemImage: notice.symbol)
            Button(notice.action, action: notice.run)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
    }
}

/// What a screen of books shows while there are none: loading, what went wrong, or an empty library.
struct LibraryEmpty: View {
    @Environment(AppModel.self) private var app
    let library: LibraryModel

    var body: some View {
        if !library.books.isEmpty || library.standsIn(for: app.downloads.downloaded) {
            EmptyView()
        } else if library.isLoading {
            ProgressView("Loading your library")
        } else if let error = library.error {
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
        .bookMenu(book.id)
    }
}

/// The right pane before a book is chosen, unfolded: the books in progress as big covers, with
/// how much is left and a play button on each.
struct ContinueShelf: View {
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    let open: (String) -> Void
    @ScaledMetric(relativeTo: .body) private var scaled: CGFloat = 180
    private var cover: CGFloat { min(scaled, 280) }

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
                                LeftText(library: library, book: book).font(.subheadline).foregroundStyle(.secondary)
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
