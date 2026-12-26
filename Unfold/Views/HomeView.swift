import SwiftUI
import UnfoldKit

/// What to listen to now, in the rows the listener chose. With no connection and no library, what is on
/// this device. A wide page has two rows side by side, one on each side of an open Duo's fold.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    @Binding var path: [LibraryStop]
    @State private var showsUpNext = false
    @State private var isCustomizing = false
    let openPlayer: () -> Void
    @ScaledMetric(relativeTo: .body) private var largeScaled: CGFloat = 170
    @ScaledMetric(relativeTo: .body) private var smallScaled: CGFloat = 120
    /// The covers grow with the text until one fills a phone.
    private var large: CGFloat { min(largeScaled, 280) }
    private var small: CGFloat { min(smallScaled, 200) }
    /// Two rows side by side have covers of one size.
    private var medium: CGFloat { small + 16 }
    @Environment(\.dynamicTypeSize) private var type
    @State private var place = BookPlace()
    private var isSideBySide: Bool { place.width >= 800 && !type.isAccessibilitySize }
    /// How many books of a long list a row shows.
    private static let most = 12

    var body: some View {
        let _ = Redraws.count("HomeView")
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    // Only for signing in again: a server that is away is the sync sign's.
                    if app.signInNeeded, let notice = LibraryNotice(app: app, library: library) {
                        NoticeBox(notice: notice).padding(.horizontal)
                    }
                    if library.standsIn(for: app.downloads.downloaded) {
                        shelf(.downloaded, app.downloads.downloaded.map(\.summary), size: large) { path.append(.downloads) }
                    } else if let home = app.home {
                        let rows = home.rows.filter { isThere($0, of: home) }
                        if isSideBySide {
                            ForEach(HomeRow.pairs(rows), id: \.self) { line in
                                if line == [.thisWeek] { row(.thisWeek, of: home) } else { pair(line, of: home) }
                            }
                        } else {
                            ForEach(rows, id: \.self) { row($0, of: home) }
                        }
                    }
                }
                .padding(.vertical)
                // With nothing in it too: the message over it is as wide as it is. And never wider than the page
                // offers, as its width is measured here.
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGRect.self) { CGRect(x: $0.frame(in: .global).minX, y: 0, width: $0.size.width, height: 0) } action: { place = BookPlace($0) }
            }
            .overlay { LibraryEmpty(library: library) }
            .navigationTitle("Home")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                HomeBarItem { SyncSign(library: library, client: client, hasWords: !type.isAccessibilitySize) }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                HomeBarItem(isLast: true) { Button("Customize Home", systemImage: "slider.horizontal.3") { isCustomizing = true } }
            }
            .navigationDestination(for: LibraryStop.self) { stop in
                if let browse = app.browse {
                    LibraryStopPage(stop: stop, tools: LibraryTools(library: library, browse: browse, player: player, client: client) {
                        path.append($0)
                    }, path: $path, openPlayer: openPlayer)
                }
            }
            .refreshable { await library.load() }
            .task(id: app.home?.layout[.thisWeek]) {
                if app.home?.layout[.thisWeek] == true { await app.stats?.open() }
            }
            .sheet(isPresented: $isCustomizing) {
                if let home = app.home, let browse = app.browse { CustomizeHome(home: home, library: library, browse: browse, client: client) }
            }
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

    /// A row with nothing in it stays away.
    private func isThere(_ row: HomeRow, of home: HomeModel) -> Bool {
        row == .thisWeek ? week != nil : !books(in: row, of: home).isEmpty
    }

    @ViewBuilder private func row(_ row: HomeRow, of home: HomeModel) -> some View {
        if row == .thisWeek {
            if let seconds = week { ThisWeekCard(seconds: seconds) { openStats() } }
        } else {
            shelf(row, books(in: row, of: home), size: isSideBySide ? medium : row == .continueListening ? large : small) { openAll(of: row) }
        }
    }

    /// The last row may be alone: it stays on its side, so that no cover lies on the fold.
    private func pair(_ line: [HomeRow], of home: HomeModel) -> some View {
        HStack(alignment: .top, spacing: 0) {
            row(line[0], of: home).frame(width: place.crease)
            if line.count > 1 { row(line[1], of: home).frame(width: place.width - place.crease) }
        }
    }

    private func openAll(of row: HomeRow) {
        switch row {
        case .upNext: showsUpNext = true
        case .list(let id): path.append(.list(id))
        case .downloaded: path.append(.downloads)
        default: path.append(.row(row))
        }
    }

    private func books(in row: HomeRow, of home: HomeModel) -> [BookSummary] {
        switch row {
        case .continueListening: library.continueListening
        case .upNext: app.upNext?.books.prefix(Self.most).map(\.summary) ?? []
        case .continueSeries: Array(home.continueSeries.prefix(Self.most))
        case .recentlyAdded: Array(home.recentlyAdded.prefix(Self.most))
        case .discover: Array(home.discover.prefix(Self.most))
        case .listenAgain: Array(home.listenAgain.prefix(Self.most))
        // While there are no books the page says why, and nothing lies under that.
        case .downloaded: library.books.isEmpty ? [] : app.downloads.downloaded.prefix(Self.most).map(\.summary)
        case .thisWeek: []
        case .list(let id): home.list(id).map { Array($0.books.prefix(Self.most)) } ?? []
        }
    }

    /// The seconds heard this week. Nil with none, or before the server told.
    private var week: Double? {
        guard !library.books.isEmpty, let seconds = app.stats?.summary?.total(of: .week)?.seconds, seconds > 0 else { return nil }
        return seconds
    }

    private func play(_ book: BookSummary) {
        Task {
            await player.play(book.id)
            if player.session?.libraryItemId == book.id { openPlayer() }
        }
    }

    private func openStats() {
        app.stats?.pick(.week)
        navigation.statsPath = []
        navigation.tab = .stats
    }

    @ViewBuilder private func line(of book: BookSummary, in row: HomeRow) -> some View {
        switch row {
        case .continueListening: LeftText(library: library, book: book)
        case .continueSeries: Text(app.home?.seriesLines[book.id] ?? book.author)
        default: Text(book.author)
        }
    }

    /// The title opens everything there is of the row.
    private func shelf(_ row: HomeRow, _ books: [BookSummary], size: CGFloat, all: @escaping () -> Void) -> some View {
        let title = row.title(in: app.home)
        // Also on the downloads that stand in for the library.
        let hasPlay = row == .continueListening || library.books.isEmpty
        return VStack(alignment: .leading, spacing: 4) {
            Button(action: all) {
                HStack(spacing: 6) {
                    Text(title).font(.title2.bold()).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right").font(.headline).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityHint("Shows the whole list")
            .padding(.horizontal)
            .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(books) { book in
                        BookCard(book: book, size: size, library: library, client: client, open: { path.append(.book(book.id)) },
                                 play: hasPlay ? { play(book) } : nil) { line(of: book, in: row) }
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

/// How long the listener heard books this week. A tap opens Stats.
private struct ThisWeekCard: View {
    let seconds: Double
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            RowStack {
                Text("This Week").font(.headline)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text(DurationText.length(seconds)).foregroundStyle(.secondary).monospacedDigit()
                    Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("This Week, \(DurationText.spoken(seconds))")
        .accessibilityHint("Opens Stats")
        .padding(.horizontal)
    }
}

/// What is left of a book. A view of its own: it follows the place, which moves while a book plays.
struct LeftText: View {
    let library: LibraryModel
    let book: BookSummary

    var body: some View { Text(library.leftText(for: book)) }
}

/// A cover with how far it was heard, its title, a line about it and, in some rows, a play button.
struct BookCard<Detail: View>: View {
    let book: BookSummary
    let size: CGFloat
    let library: LibraryModel
    let client: ABSClient
    let open: () -> Void
    let play: (() -> Void)?
    @ViewBuilder let detail: () -> Detail
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: open) {
                CoverView(bookID: book.id, client: client, size: size)
                    .overlay(alignment: .bottom) { CoverPlace(book: book, library: library, saysDownloaded: false) }
                    .shadow(radius: 6, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(book.title)
            .accessibilityHint("Shows the book")
            .modifier(SpokenPlace(book: book, library: library))
            .bookMenu(book.id)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(type.isAccessibilitySize ? 4 : 2)
                    detail().font(.footnote).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? 3 : 1)
                }
                .accessibilityElement(children: .combine)
                if let play {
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

/// For VoiceOver, what is drawn on the cover: finished, or what is left of a book that was begun. A modifier
/// of its own: it follows the place.
private struct SpokenPlace: ViewModifier {
    let book: BookSummary
    let library: LibraryModel

    func body(content: Content) -> some View {
        let place = library.progress[book.id]
        content.accessibilityValue(place.map { $0.isFinished || $0.currentTime > 0 } == true ? library.leftText(for: book) : "")
    }
}

/// Every book of a row on Home, each with where the listener is in it.
struct HomeRowPage: View {
    let row: HomeRow
    let tools: LibraryTools
    @Environment(AppModel.self) private var app

    private var books: [BookSummary] {
        switch row {
        case .continueListening: tools.library.continueListening
        case .continueSeries: app.home?.continueSeries ?? []
        case .recentlyAdded: app.home?.recentlyAdded ?? []
        case .discover: app.home?.discover ?? []
        case .listenAgain: app.home?.listenAgain ?? []
        // These have a page of their own.
        case .upNext, .downloaded, .thisWeek, .list: []
        }
    }

    var body: some View {
        let books = books
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(books) { book in
                    LibraryRow(book: book, number: row == .continueSeries ? app.home?.seriesLines[book.id] : nil, tools: tools)
                    Divider()
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .overlay { if books.isEmpty { ContentUnavailableView("No Books Here Now", systemImage: row.symbol) } }
        .navigationTitle(row.title(in: app.home))
        .inlineTitle()
    }
}
