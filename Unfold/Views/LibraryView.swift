import SwiftUI
import UnfoldKit

/// The Library: a switch for its five pages, and what is opened from them. In a narrow window a page
/// pushes the book; in a wide one, lying or upright, the two are side by side, and the list can be put
/// away. The system's split view hides the pages upright.
struct LibraryView: View {
    @Bindable var library: LibraryModel
    let browse: BrowseModel
    let player: Player
    let client: ABSClient
    @Bindable var navigation: Navigation
    /// Room for the book beside the page.
    let isWide: Bool
    let openPlayer: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// With nothing chosen there would be nothing without the list.
    private var hidesList: Bool { isWide && navigation.isListHidden && !navigation.libraryPath.isEmpty }

    private var path: Binding<[LibraryStop]> {
        Binding(get: { isWide ? [] : navigation.libraryPath }, set: { if !isWide { navigation.libraryPath = $0 } })
    }

    /// Beside the page: what stands on the first thing opened.
    private var rest: Binding<[LibraryStop]> {
        Binding(get: { Array(navigation.libraryPath.dropFirst()) },
                set: { navigation.libraryPath = Array(navigation.libraryPath.prefix(1)) + $0 })
    }

    var body: some View {
        let _ = Redraws.count("LibraryView")
        GeometryReader { space in
            let half = isWide ? min(400, space.size.width / 2) : space.size.width
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    list
                    if isWide { Divider().ignoresSafeArea() }
                }
                .frame(width: half)
                .opacity(hidesList ? 0 : 1)
                .accessibilityHidden(hidesList)
                if isWide { chosen.frame(width: space.size.width - (hidesList ? 0 : half)) }
            }
            // The list stays as it is and goes off to the side.
            .frame(width: space.size.width, alignment: .trailing)
            .animation(reduceMotion ? nil : .smooth, value: hidesList)
        }
    }

    private var list: some View {
        NavigationStack(path: path) {
            LibraryPages(tools: tools { navigation.libraryPath = [$0] }, navigation: navigation,
                         chosen: isWide ? navigation.libraryPath.first : nil)
                // The system keeps the room of the menu at the side free in every list, this one in the middle too.
                .ignoresSafeArea(isWide ? .container : [], edges: .trailing)
                .navigationDestination(for: LibraryStop.self) { page($0) }
        }
    }

    /// What was opened from the list, beside it or in its place.
    @ViewBuilder private var chosen: some View {
        if let first = navigation.libraryPath.first {
            NavigationStack(path: rest) {
                page(first)
                    .toolbar {
                        // First, so it is in the same place with the list and without.
                        listButton
                        if hidesList {
                            ToolbarSpacer(.fixed, placement: .topBarLeading)
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Back", systemImage: "chevron.backward") { navigation.libraryPath = [] }
                            }
                        }
                    }
                    .navigationDestination(for: LibraryStop.self) { page($0).toolbar { listButton } }
            }
            .id(first)
        } else {
            NavigationStack {
                if !library.continueListening.isEmpty {
                    ContinueShelf(library: library, player: player, client: client) { navigation.libraryPath = [.book($0)] }
                } else {
                    ContentUnavailableView("Choose a Book", systemImage: "book")
                }
            }
        }
    }

    private var listButton: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(navigation.isListHidden ? "Show List" : "Hide List", systemImage: "sidebar.left") { navigation.isListHidden.toggle() }
        }
    }

    private func page(_ stop: LibraryStop) -> some View {
        LibraryStopPage(stop: stop, tools: tools { navigation.libraryPath.append($0) }, path: $navigation.libraryPath, openPlayer: openPlayer)
    }

    private func tools(_ open: @escaping (LibraryStop) -> Void) -> LibraryTools {
        LibraryTools(library: library, browse: browse, player: player, client: client, open: open)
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
        RowStack {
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
