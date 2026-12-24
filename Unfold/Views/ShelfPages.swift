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
        let isOfOne = authors.count < 2
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PageHead(name: shelf.name, detail: detail) {
                    if shelf.kind == .series {
                        SeriesCovers(shelf: shelf, tools: tools, height: $0)
                    } else {
                        ShelfPicture(shelf: shelf, client: tools.client, size: $0)
                    }
                } action: {
                    if shelf.kind == .series {
                        SeriesFigures(shelf: shelf, library: tools.library)
                        SeriesButton(shelf: shelf, tools: tools, openPlayer: openPlayer)
                        DownloadRest(shelf: shelf, tools: tools)
                    }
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

    /// As the book list writes them, so a book by two is of another author line.
    private var authors: [String] {
        shelf.entries.reduce(into: []) { if !$0.contains($1.book.author) { $0.append($1.book.author) } }
    }

    private var detail: String {
        switch shelf.kind {
        case .series:
            let authors = authors
            return authors.count > 2 ? "Several authors" : authors.joined(separator: ", ")
        case .author, .narrator:
            let series = shelf.groups.count { $0.series != nil }
            return bookCount(shelf.count) + (series == 0 ? "" : " · \(series) series")
        }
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

/// Up to five books of a series side by side, with the one its button plays in front. A view of its own:
/// it follows the places. Where there is less room they are smaller.
private struct SeriesCovers: View {
    let shelf: Shelf
    let tools: LibraryTools
    let height: CGFloat

    var body: some View {
        let current = shelf.next(in: tools.library.progress)?.book.id
        let books = shelf.around(current, most: 5)
        let front = books.firstIndex { $0.id == current } ?? 0
        ViewThatFits(in: .horizontal) {
            row(books, front: front, height: height)
            row(books, front: front, height: height * 0.75)
            row(books, front: front, height: height * 0.66)
            row(books, front: front, height: height * 0.58)
        }
        .accessibilityHidden(true)
    }

    /// Each covers a part of the next one out from the front.
    private func row(_ books: [BookSummary], front: Int, height: CGFloat) -> some View {
        let side = height * 0.86
        return HStack(spacing: -side * 0.4) {
            ForEach(Array(books.enumerated()), id: \.element.id) { place, book in
                CoverView(bookID: book.id, client: tools.client, size: place == front ? height : side)
                    .overlay { if place == front { RoundedRectangle(cornerRadius: height > 100 ? 12 : 6).stroke(.tint, lineWidth: 3) } }
                    .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
                    .zIndex(-Double(abs(place - front)))
            }
        }
    }
}

/// The whole of a series: its books and hours, how many are finished, and how much was listened to and is
/// left. A view of its own: it follows the places.
private struct SeriesFigures: View {
    let shelf: Shelf
    let library: LibraryModel

    var body: some View {
        let sum = shelf.figures(in: library.progress)
        let hasTimes = sum.length > 0
        VStack(spacing: 10) {
            Text(bookCount(shelf.count) + (hasTimes ? " · \(DurationText.short(sum.length))" : ""))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) { figures(sum, hasTimes: hasTimes) }
                VStack(spacing: 10) { figures(sum, hasTimes: hasTimes) }
            }
            if hasTimes, sum.withoutLength > 0 {
                Text("The times leave out \(bookCount(sum.withoutLength)) of unknown length.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .font(.subheadline)
    }

    @ViewBuilder private func figures(_ sum: Shelf.Figures, hasTimes: Bool) -> some View {
        figure("\(sum.finished) of \(shelf.count)", "Finished")
        if hasTimes {
            figure(DurationText.short(sum.listened), "Listened", spoken: DurationText.spoken(sum.listened))
            figure(DurationText.short(sum.left), "Left", spoken: DurationText.spoken(sum.left))
        }
    }

    private func figure(_ value: String, _ name: String, spoken: String? = nil) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).monospacedDigit()
            Text(name).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(spoken ?? value)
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
            BigButton(title: isPlaying ? "Now Playing" : next.title) {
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
            Text("\(next.book.title) · \(tools.library.leftText(for: next.book))")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    private func play(_ book: BookSummary) { Task { await app.play(book.id) } }
}

/// Asks for every book of a series that is still to be heard and not on this device. A view of its own: a
/// download under way moves many times a second.
private struct DownloadRest: View {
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
        VStack(spacing: 6) {
            if !rest.isEmpty {
                Button("Download the Rest (\(rest.count))", systemImage: "arrow.down.circle") { asks = true }
                    .buttonStyle(.bordered)
                    .disabled(isAsking)
                    .confirmationDialog("Download \(bookCount(rest.count))?", isPresented: $asks, titleVisibility: .visible) {
                        Button("Download") { Task { await download(rest) } }
                    } message: {
                        Text("About \(DownloadsView.text(DownloadsModel.room(for: rest))) on this device.")
                    }
            }
            if coming > 0 { Text("Downloading \(bookCount(coming))").font(.footnote).foregroundStyle(.secondary) }
            if let reason = rest.lazy.compactMap({ reason($0.id) }).first {
                Text(reason).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .alert("Couldn't Download All", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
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
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(title).onAccent().frame(maxWidth: 320) }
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
