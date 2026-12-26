import SwiftUI
import UnfoldKit

/// What to listen to now: the books in progress, then what is new. With no connection, what is on
/// this device.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    @Binding var path: [LibraryStop]
    @State private var showsUpNext = false
    let openPlayer: () -> Void
    @ScaledMetric(relativeTo: .body) private var largeScaled: CGFloat = 170
    @ScaledMetric(relativeTo: .body) private var smallScaled: CGFloat = 120
    /// The covers grow with the text until one fills a phone.
    private var large: CGFloat { min(largeScaled, 280) }
    private var small: CGFloat { min(smallScaled, 200) }

    var body: some View {
        let _ = Redraws.count("HomeView")
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let notice = LibraryNotice(app: app, library: library) {
                        NoticeBox(notice: notice).padding(.horizontal)
                    }
                    if library.standsIn(for: app.downloads.downloaded) {
                        shelf("Downloaded", app.downloads.downloaded.map(\.summary), size: large) { Text($0.author) }
                    } else {
                        shelf("Continue Listening", library.continueListening, size: large) { LeftText(library: library, book: $0) }
                        upNextShelf
                        if let home = app.home {
                            shelf("Continue Series", Array(home.continueSeries.prefix(12)), size: small) { Text(home.seriesLines[$0.id] ?? $0.author) }
                        }
                        shelf("Recently Added", library.recentlyAdded, size: small) { Text($0.author) }
                        if let home = app.home {
                            shelf("Discover", Array(home.discover.prefix(12)), size: small) { Text($0.author) }
                        }
                    }
                }
                .padding(.vertical)
                // With nothing in it too: the message over it is as wide as it is.
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay { LibraryEmpty(library: library) }
            .navigationTitle("Home")
            .navigationDestination(for: LibraryStop.self) { stop in
                if let browse = app.browse {
                    LibraryStopPage(stop: stop, tools: LibraryTools(library: library, browse: browse, player: player, client: client) {
                        path.append($0)
                    }, path: $path, openPlayer: openPlayer)
                }
            }
            .refreshable { await library.load() }
            .sheet(isPresented: $showsUpNext) {
                NavigationStack {
                    PanelView(panel: .upNext, player: player, client: client, bookmarks: nil) { showsUpNext = false }
                        .navigationTitle(PlayerPanel.upNext.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showsUpNext = false } }
                        }
                        .barStays()
                }
            }
        }
    }

    /// The first ten; the title opens the whole list. With nothing in it the row stays away, and the list
    /// is still in the player.
    @ViewBuilder private var upNextShelf: some View {
        if let upNext = app.upNext {
            shelf("Up Next", upNext.books.prefix(10).map(\.summary), size: small, all: { showsUpNext = true }) { Text($0.author) }
        }
    }

    @ViewBuilder private func shelf(_ title: String, _ books: [BookSummary], size: CGFloat, all: (() -> Void)? = nil,
                                    @ViewBuilder detail: @escaping (BookSummary) -> some View) -> some View {
        if !books.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if let all {
                        Button(action: all) {
                            HStack(spacing: 6) {
                                Text(title).font(.title2.bold())
                                Image(systemName: "chevron.right").font(.headline).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(title)
                        .accessibilityHint("Shows the whole list")
                    } else {
                        Text(title).font(.title2.bold())
                    }
                }
                .padding(.horizontal)
                .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(books) { book in
                            BookCard(book: book, size: size, client: client) { detail(book) } open: { path.append(.book(book.id)) } play: {
                                Task {
                                    await player.play(book.id)
                                    if player.session?.libraryItemId == book.id { openPlayer() }
                                }
                            }
                        }
                    }
                    .scrollTargetLayout()
                    // Room for the covers' shadows.
                    .padding(.vertical, 8)
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                // It would go on into the margin where the system puts the tabs at the side.
                .clipped()
            }
        }
    }
}

/// What is left of a book. A view of its own: it follows the place, which moves while a book plays.
struct LeftText: View {
    let library: LibraryModel
    let book: BookSummary

    var body: some View { Text(library.leftText(for: book)) }
}

/// A cover with its title, a line about it and, on the larger ones, a play button.
struct BookCard<Detail: View>: View {
    let book: BookSummary
    let size: CGFloat
    let client: ABSClient
    @ViewBuilder let detail: () -> Detail
    let open: () -> Void
    let play: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: open) {
                CoverView(bookID: book.id, client: client, size: size).shadow(radius: 6, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(book.title)
            .accessibilityHint("Shows the book")
            .bookMenu(book.id)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    detail().font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                if size >= 150 {
                    Spacer(minLength: 4)
                    Button("Play \(book.title)", systemImage: "play.circle.fill", action: play)
                        .labelStyle(.iconOnly)
                        .font(.title)
                }
            }
        }
        .frame(width: size, alignment: .leading)
    }
}
