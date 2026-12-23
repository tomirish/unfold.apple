import SwiftUI
import UnfoldKit

/// Whatever was opened from the Library or a search.
struct LibraryStopPage: View {
    let stop: LibraryStop
    let tools: LibraryTools
    let openPlayer: () -> Void

    var body: some View {
        switch stop {
        case .downloads: DownloadsView()
        case .book(let id):
            BookView(bookID: id, player: tools.player, client: tools.client, openPlayer: openPlayer).id(id)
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
            Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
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
                    ShelfPicture(shelf: shelf, client: tools.client, size: $0)
                } action: {
                    if shelf.kind == .series { SeriesButton(shelf: shelf, tools: tools, openPlayer: openPlayer) }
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
            return "\(authors.count > 2 ? "Several authors" : authors.joined(separator: ", ")) · \(bookCount(shelf.count))"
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
            Button { tools.open(.shelf("\(Shelf.Kind.series.rawValue) \(series)")) } label: {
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
            let finished = shelf.finished(in: places)
            if finished > 0 { Text("\(finished) of \(shelf.count) finished").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func play(_ book: BookSummary) { Task { await app.play(book.id) } }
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
