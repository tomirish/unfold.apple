import SwiftUI
import UnfoldKit

/// Whatever was opened from Home, the Library or a search.
struct LibraryStopPage: View {
    let stop: LibraryStop
    let tools: LibraryTools
    /// What it stands on.
    @Binding var path: [LibraryStop]
    let openPlayer: () -> Void

    var body: some View {
        switch stop {
        case .downloads: DownloadsView()
        case .book(let id):
            BookView(bookID: id, player: tools.player, client: tools.client, openPlayer: openPlayer).id(id)
                .environment(\.openSeries) { Navigation.goToSeries($0, in: &path) }
        case .shelf(let id):
            // As it is now: the library may load again while the page is open.
            if let shelf = tools.browse.shelf(id) {
                ShelfPage(shelf: shelf, tools: tools, openPlayer: openPlayer)
            } else {
                Gone(isWorking: tools.browse.isWorking)
            }
        case .list(let id):
            if let list = tools.browse.lists?.first(where: { $0.id == id }) {
                ListPage(list: list, tools: tools, openPlayer: openPlayer)
            } else {
                Gone(isWorking: tools.browse.isWorking)
            }
        }
    }
}

private struct Gone: View {
    let isWorking: Bool

    var body: some View {
        if isWorking {
            ProgressView()
        } else {
            ContentUnavailableView("Not in This Library", systemImage: "books.vertical")
        }
    }
}

/// The top of a page about more than one book.
private struct PageHead<Picture: View, Action: View>: View {
    let name: String
    let detail: String
    @ViewBuilder let picture: (CGFloat) -> Picture
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: 8) {
            picture(160).padding(.bottom, 6)
            Text(name).font(.title2.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            action()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical)
    }
}

/// A series in its order with one button, or an author's or narrator's books by series.
private struct ShelfPage: View {
    let shelf: Shelf
    let tools: LibraryTools
    let openPlayer: () -> Void

    var body: some View {
        let isOfOne = shelf.authorLines.count < 2
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if shelf.kind == .series {
                    SeriesHead(shelf: shelf, tools: tools, openPlayer: openPlayer)
                } else {
                    PageHead(name: shelf.name, detail: detail) { ShelfPicture(shelf: shelf, client: tools.client, size: $0) } action: {}
                }
                ForEach(shelf.groups) { group in
                    if shelf.kind != .series { heading(group) }
                    ForEach(group.entries) { entry in
                        LibraryRow(book: entry.book, number: number(entry, in: group), showsAuthor: !isOfOne, tools: tools)
                        Divider()
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .inlineTitle()
    }

    /// Of an author or narrator.
    private var detail: String {
        let series = shelf.groups.count { $0.series != nil }
        return bookCount(shelf.count) + (series == 0 ? "" : " · \(series) series")
    }

    private func number(_ entry: Shelf.Entry, in group: Shelf.Group) -> String? {
        guard let number = entry.number else { return group.series == nil ? entry.series : nil }
        // Among the others it says which series it is alone of.
        return group.series == nil ? entry.series.map { "\($0), Book \(number)" } : "Book \(number)"
    }

    @ViewBuilder private func heading(_ group: Shelf.Group) -> some View {
        if let series = group.series {
            Button { tools.open(.shelf(Shelf.id(.series, series))) } label: {
                HStack {
                    Text(series).font(.title3.bold()).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .padding(.top, 20)
                .padding(.bottom, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
        } else if shelf.groups.count > 1 {
            Text("Other Books").font(.title3.bold()).padding(.top, 20).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
        }
    }
}

/// A series above its books: what it is, its covers as a folded strip, how far it was heard, and the
/// button that goes on with it.
private struct SeriesHead: View {
    let shelf: Shelf
    let tools: LibraryTools
    let openPlayer: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(shelf.name).font(.title.bold()).accessibilityAddTraits(.isHeader)
            SeriesFacts(shelf: shelf, library: tools.library).padding(.top, 2)
            SeriesStrip(shelf: shelf, tools: tools).padding(.top, 16)
            SeriesProgress(shelf: shelf, library: tools.library).padding(.top, 12)
            SeriesButton(shelf: shelf, tools: tools, openPlayer: openPlayer).padding(.top, 10)
            BooksHeading(shelf: shelf, tools: tools).padding(.top, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A view of its own: it follows the places.
private struct SeriesFacts: View {
    let shelf: Shelf
    let library: LibraryModel

    var body: some View {
        Text(shelf.facts(in: library.progress)).font(.subheadline).foregroundStyle(.secondary)
    }
}

/// The strip of covers, open at the book the button plays. A view of its own: it follows the places.
private struct SeriesStrip: View {
    let shelf: Shelf
    let tools: LibraryTools

    var body: some View {
        let books = shelf.entries.map(\.id), current = shelf.next(in: tools.library.progress)?.book.id
        FoldedStripView(bookIDs: books, client: tools.client, open: books.firstIndex { $0 == current } ?? 0) {
            tools.open(.book($0))
        }
    }
}

/// A line with a piece for every book, as long as the book is and filled as far as it was heard, with the
/// times under it. A view of its own: it follows the places.
private struct SeriesProgress: View {
    let shelf: Shelf
    let library: LibraryModel
    @Environment(\.accent) private var accent

    var body: some View {
        let sum = shelf.figures(in: library.progress), pieces = shelf.pieces(in: library.progress)
        VStack(alignment: .leading, spacing: 7) {
            Canvas { context, size in
                for (piece, span) in zip(pieces, Shelf.spans(of: pieces, width: size.width)) {
                    let place = CGRect(x: span.x, y: 0, width: span.width, height: size.height)
                    var book = context
                    book.clip(to: Path(roundedRect: place, cornerRadius: min(3, span.width / 2)))
                    book.fill(Path(place), with: .style(.quaternary))
                    book.fill(Path(CGRect(x: span.x, y: 0, width: span.width * piece.heard, height: size.height)), with: .color(accent))
                }
            }
            .frame(height: 12)
            if sum.length > 0 {
                let listened = Text("\(DurationText.length(sum.listened)) listened"), left = Text("\(DurationText.length(sum.left)) left")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        listened
                        Spacer(minLength: 0)
                        left
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        listened
                        left
                    }
                }
                if sum.withoutLength > 0 { Text("The times leave out \(bookCount(sum.withoutLength)) of unknown length.") }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue(sum.spoken(of: shelf.count)
            + (sum.length > 0 && sum.withoutLength > 0 ? ". The times leave out \(bookCount(sum.withoutLength)) of unknown length." : ""))
    }
}

/// Start, Carry On or Listen Again, and which book that is. A view of its own: it follows the places.
private struct SeriesButton: View {
    let shelf: Shelf
    let tools: LibraryTools
    let openPlayer: () -> Void
    @Environment(AppModel.self) private var app
    @State private var asksAgain = false

    var body: some View {
        let places = tools.library.progress
        if let next = shelf.next(in: places) {
            let isPlaying = tools.player.session?.libraryItemId == next.book.id && tools.player.isPlaying
            BigButton(title: isPlaying ? "Now Playing" : next.title, detail: "\(next.book.title) · \(tools.library.leftText(for: next.book))") {
                if isPlaying {
                    openPlayer()
                } else if case .again = next {
                    asksAgain = true
                } else {
                    play(next.book)
                }
            }
            .confirmationDialog("Listen to this series again?", isPresented: $asksAgain, titleVisibility: .visible) {
                Button("Listen Again") { play(next.book) }
            } message: {
                Text("“\(next.book.title)” starts from its beginning.")
            }
        }
    }

    private func play(_ book: BookSummary) { Task { await app.play(book.id) } }
}

/// "Books", and the button that asks for every one still to be heard and not on this device. A view of its
/// own: a download under way moves many times a second.
private struct BooksHeading: View {
    let shelf: Shelf
    let tools: LibraryTools
    @Environment(AppModel.self) private var app
    @State private var asks = false
    @State private var isAsking = false
    @State private var problem: String?

    var body: some View {
        let books = shelf.entries.map(\.book).filter(\.isPlayable)
        let rest = books.filter { app.downloads.canAsk(for: $0.id) && tools.library.progress[$0.id]?.isFinished != true }
        let coming = books.count { !app.downloads.canAsk(for: $0.id) && !app.downloads.isDownloaded($0.id) }
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    title
                    Spacer(minLength: 0)
                    button(rest)
                }
                VStack(alignment: .leading, spacing: 0) {
                    title
                    button(rest)
                }
            }
            if coming > 0 { Text("Downloading \(bookCount(coming))").font(.footnote).foregroundStyle(.secondary) }
            if let reason = rest.lazy.compactMap({ reason($0.id) }).first {
                Text(reason).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .alert("Couldn't Download All", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    /// As high as the button, so nothing moves when that goes. VoiceOver comes to the title first.
    private var title: some View {
        Text("Books").font(.title3.bold()).frame(minHeight: 44).accessibilityAddTraits(.isHeader).accessibilitySortPriority(1)
    }

    @ViewBuilder private func button(_ rest: [BookSummary]) -> some View {
        if !rest.isEmpty {
            Button { asks = true } label: {
                Label("Download the Rest (\(rest.count))", systemImage: "arrow.down.circle")
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .disabled(isAsking)
            .confirmationDialog("Download \(bookCount(rest.count))?", isPresented: $asks, titleVisibility: .visible) {
                Button("Download") { Task { await download(rest) } }
            } message: {
                Text("About \(DownloadsView.text(DownloadsModel.room(for: rest))) on this device.")
            }
        }
    }

    /// Why a book did not come.
    private func reason(_ id: String) -> String? {
        if case .failed(let reason) = app.downloads.state(of: id) { reason } else { nil }
    }

    private func download(_ books: [BookSummary]) async {
        isAsking = true
        do {
            try await app.downloads.download(books.map(\.id), client: tools.client)
        } catch {
            problem = SignInModel.message(for: error)
        }
        isAsking = false
    }
}

private extension Shelf.Next {
    var title: String {
        switch self {
        case .start: "Start"
        case .carryOn: "Carry On"
        case .again: "Listen Again"
        }
    }
}

private struct BigButton: View {
    let title: String
    /// Which book it is about. With it the button is as wide as the page.
    var detail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text(title).fontWeight(detail == nil ? nil : .semibold)
                if let detail { Text(detail).font(.footnote) }
            }
            .multilineTextAlignment(.center)
            .onAccent()
            .frame(maxWidth: detail == nil ? 320 : .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding(.top, 6)
    }
}

/// A playlist or a collection. Played, its books go to Up Next from there on, and it stays as it is.
private struct ListPage: View {
    let list: BookList
    let tools: LibraryTools
    let openPlayer: () -> Void

    var body: some View {
        let ids = list.books.map(\.id)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PageHead(name: list.name, detail: list.detail) {
                    ShelfPicture(covers: list.covers, client: tools.client, size: $0)
                } action: {
                    ListButton(list: list, ids: ids, tools: tools, openPlayer: openPlayer)
                }
                ForEach(list.books) { book in
                    LibraryRow(book: book, list: ids, tools: tools)
                    Divider()
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .inlineTitle()
    }
}

private struct ListButton: View {
    let list: BookList
    let ids: [String]
    let tools: LibraryTools
    let openPlayer: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        if let book = list.next(in: tools.library.progress) {
            let isPlaying = tools.player.session?.libraryItemId == book.id && tools.player.isPlaying
            BigButton(title: isPlaying ? "Now Playing" : "Play") {
                if isPlaying { openPlayer() } else { Task { await app.play(book.id, from: ids) } }
            }
            Text("\(book.title) · \(tools.library.leftText(for: book))")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }
}
