import SwiftUI
import UnfoldKit

/// The main screen. Folded, one column that pushes the book; unfolded on the Duo, the library and
/// the book side by side.
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @Bindable var library: LibraryModel
    let player: Player
    let client: ABSClient
    @State private var selection: String?
    @State private var showAccount = false
    @State private var showNowPlaying = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                if library.search.isEmpty, !library.continueListening.isEmpty {
                    Section("Continue Listening") {
                        ForEach(library.continueListening) { book in
                            BookRow(book: book, detail: library.leftText(for: book), client: client)
                                .tag(book.id)
                        }
                    }
                }
                Section("All Books") {
                    ForEach(library.shown) { book in
                        BookRow(book: book, detail: "\(book.author) · \(DurationText.length(book.duration))", client: client)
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
                    Button("Account", systemImage: accountSymbol) { showAccount = true }
                }
            }
            .overlay {
                if library.books.isEmpty, !library.isLoading {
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
                BookView(bookID: selection, player: player, client: client) { showNowPlaying = true }
                    .id(selection)
            } else {
                ContentUnavailableView("Choose a Book", systemImage: "book")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if player.session != nil {
                MiniPlayerBar(player: player, client: client) { showNowPlaying = true }
            }
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView(player: player, client: client)
        }
        .sheet(isPresented: $showAccount) {
            AccountView()
        }
        .task { await library.load() }
        .onChange(of: library.error) { _, error in
            if error == .signedOut { Task { await app.signOut() } }
        }
    }

    /// The person's initial as a system symbol, as the house style asks.
    private var accountSymbol: String {
        let first = app.credentials?.username.lowercased().first
        if let first, first.isLetter, first.isASCII { return "\(first).circle.fill" }
        return "person.crop.circle"
    }
}

struct BookRow: View {
    let book: BookSummary
    let detail: String
    let client: ABSClient

    var body: some View {
        HStack(spacing: 12) {
            CoverView(bookID: book.id, client: client, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
