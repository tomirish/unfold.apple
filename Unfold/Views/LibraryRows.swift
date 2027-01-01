import SwiftUI
import UnfoldKit

/// What every page of the Library and the search need, and what a tap there does.
@MainActor
struct LibraryTools {
    let library: LibraryModel
    let browse: BrowseModel
    let player: Player
    let client: ABSClient
    let open: (LibraryStop) -> Void

    /// A book of Up Next with all the library knows of it.
    func summary(of book: UpNextBook) -> BookSummary { browse.book(book.id) ?? book.summary }
}

/// A book with where the listener is in it. A tap opens it; its button plays it, and the list stays.
struct LibraryRow: View {
    /// Where the narrator stands: on a line of their own, so that neither name cuts the other, or after
    /// "Book 3" where the page has said who the author is.
    enum NarratorPlace {
        case ownLine, afterNumber, nowhere
    }

    let book: BookSummary
    /// Before the author: "Book 3".
    var number: String?
    /// Not where the whole page is of one author.
    var showsAuthor = true
    var narrator = NarratorPlace.ownLine
    /// The list it is played from, which goes on after it.
    var list: [String]?
    var isChosen = false
    /// After the time left: "225 MB".
    var note: String?
    /// It can't play now, which stands in place of the time.
    var isAway = false
    /// Puts it first, where the listener has the order. In its menu.
    var moveUp: (() -> Void)?
    let tools: LibraryTools
    static let cover: CGFloat = 60
    @ScaledMetric(relativeTo: .headline) private var scaled = cover
    private var cover: CGFloat { min(scaled, 90) }
    @Environment(\.dynamicTypeSize) private var type
    /// Very large text gets the lines it needs.
    private func lines(_ usual: Int) -> Int? { type.isAccessibilitySize ? nil : usual }

    var body: some View {
        RowStack(spacing: 4) {
            Button { tools.open(.book(book.id)) } label: {
                RowStack {
                    CoverView(bookID: book.id, client: tools.client, size: cover)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(book.title).font(.headline).lineLimit(lines(2))
                        let reader = narrator == .nowhere ? nil : tools.browse.readBy(book)
                        let line = [number, showsAuthor ? book.author : nil, narrator == .afterNumber ? reader : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                        if !line.isEmpty { Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(lines(1)) }
                        if narrator == .ownLine, let reader { Text(reader).font(.footnote).foregroundStyle(.secondary).lineLimit(lines(1)) }
                        PlaceLine(book: book, library: tools.library, note: note, isAway: isAway)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            if !book.isPDF { PlayBookButton(book: book, list: list, player: tools.player) }
        }
        .padding(.vertical, 8)
        .background(isChosen ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12).inset(by: -8))
        .bookMenu(book.id, isPlayable: book.isPlayable, isPDF: book.isPDF, moveUp: moveUp)
    }
}

extension View {
    /// The same row in a list of the system's, which can be swiped and dragged: its edges, and the line under it.
    func inLibraryList() -> some View {
        listSides()
            .listRowBackground(Color(.systemBackground))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
            .listSectionSeparator(.hidden, edges: .top)
    }

    /// A row that begins and ends where those of the other pages do. The Mac's lists put 8 points of their own beside it.
    func listSides(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        #if os(macOS)
        listRowInsets(EdgeInsets(top: top, leading: 8, bottom: bottom, trailing: 8))
        #else
        listRowInsets(EdgeInsets(top: top, leading: 16, bottom: bottom, trailing: 16))
        #endif
    }

    /// The same for what stands over and under the rows, where the Mac takes no insets.
    func headingSides(bottom: CGFloat = 0) -> some View {
        #if os(macOS)
        padding(.horizontal, 8)
        #else
        listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: bottom, trailing: 16))
        #endif
    }
}

/// Over the rows of such a list, as "Books" is on a series' page.
struct ListHeading: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(.title3.bold()).foregroundStyle(Color.primary).textCase(nil).frame(minHeight: 44).accessibilityAddTraits(.isHeader)
    }
}

/// A title that opens everything there is of what stands under it.
struct MoreTitle: View {
    let title: String
    let open: () -> Void

    init(_ title: String, open: @escaping () -> Void) {
        self.title = title
        self.open = open
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Text(title).font(.title2.bold()).multilineTextAlignment(.leading)
                Image(systemName: "chevron.forward").font(.headline).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the whole list")
        .accessibilityAddTraits(.isHeader)
    }
}

/// How far a book was heard and what is left of it, and whether it is on this device. A view of its
/// own: the places move while a book plays.
struct PlaceLine: View {
    let book: BookSummary
    let library: LibraryModel
    var note: String?
    var isAway = false

    private var place: MediaProgress? { library.progress[book.id] }
    private var isBegun: Bool { place.map { !$0.isFinished && $0.currentTime > 0 } ?? false }

    var body: some View {
        HStack(spacing: 8) {
            if library.downloadedIDs.contains(book.id) {
                Image(systemName: "arrow.down.circle.fill").accessibilityLabel("Downloaded")
            }
            // As on a finished cover.
            if place?.isFinished == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityHidden(true) }
            if isBegun, let place {
                HeardBar(part: place.currentTime / max(1, book.duration)).frame(minWidth: 24, maxWidth: 72)
            }
            Text([isAway ? UpNextBook.needsConnection : library.leftText(for: book), note].compactMap(\.self).joined(separator: " · ")).layoutPriority(1)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// Plays a book, or pauses the one that plays. The screen stays where it is.
struct PlayBookButton: View {
    let book: BookSummary
    var list: [String]?
    let player: Player
    @Environment(AppModel.self) private var app

    private var plays: Bool { player.session?.libraryItemId == book.id && player.isPlaying }

    var body: some View {
        Button("\(plays ? "Pause" : "Play") \(book.title)", systemImage: plays ? "pause.circle.fill" : "play.circle.fill") {
            Task {
                if plays { await player.pause() } else { await app.play(book.id, from: list) }
            }
        }
        .labelStyle(.iconOnly)
        .font(.title)
        .buttonStyle(.borderless)
        .frame(minWidth: 44, minHeight: 44)
        .disabled(!book.isPlayable)
    }
}

/// A book on a wall of covers.
struct CoverCell: View {
    let book: BookSummary
    var isChosen = false
    let tools: LibraryTools
    @Environment(\.dynamicTypeSize) private var type
    #if os(macOS)
    @State private var isPointedAt = false
    #else
    private let isPointedAt = false
    #endif

    var body: some View {
        Button { tools.open(.book(book.id)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Square { CoverView(bookID: book.id, client: tools.client, size: $0) }
                    .overlay(alignment: .bottom) { if !isPointedAt { CoverPlace(book: book, library: tools.library) } }
                    .overlay { if isChosen { RoundedRectangle(cornerRadius: 12).stroke(.tint, lineWidth: 3) } }
                #if os(macOS)
                CoverWords(book: book, library: tools.library)
                #else
                Text(book.title).font(.footnote.weight(.medium)).lineLimit(type.isAccessibilitySize ? 4 : 2, reservesSpace: !type.isAccessibilitySize).multilineTextAlignment(.leading)
                #endif
            }
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .overlay(alignment: .top) {
            if isPointedAt { Square { _ in Color.clear }.overlay(alignment: .bottomTrailing) { PlayOnCover(book: book, player: tools.player) } }
        }
        .onHover { isPointedAt = $0 && !book.isPDF }
        #endif
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .bookMenu(book.id, isPlayable: book.isPlayable, isPDF: book.isPDF)
    }
}

#if os(macOS)
/// Under a cover there is room for who wrote it and what is left of it. A view of its own: the places move while a book plays.
private struct CoverWords: View {
    let book: BookSummary
    let library: LibraryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(book.title).font(.headline)
            Group {
                Text(book.author)
                Text(library.leftText(for: book)).monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }
}

/// Play on the cover the pointer is over, in the place of its marks. Without a pointer it is in the menu of the book.
private struct PlayOnCover: View {
    let book: BookSummary
    let player: Player

    var body: some View {
        PlayBookButton(book: book, player: player)
            .symbolRenderingMode(.palette)
            .foregroundStyle(Color("OnAccent"), .tint)
            .shadow(radius: 3)
    }
}
#endif

/// What stands for a series, an author, a narrator or a list: its covers, or the author's photo.
struct ShelfPicture: View {
    let covers: [BookSummary]
    var author: (name: String, photoID: String?)?
    let client: ABSClient
    let size: CGFloat

    var body: some View {
        if let author {
            AuthorFace(name: author.name, photoID: author.photoID, client: client, size: size)
        } else {
            CoverStack(books: covers, client: client, size: size)
        }
    }
}

extension ShelfPicture {
    init(shelf: Shelf, client: ABSClient, size: CGFloat) {
        self.init(covers: shelf.kind == .author ? [] : shelf.covers, author: shelf.kind == .author ? (shelf.name, shelf.photoID) : nil,
                  client: client, size: size)
    }
}

/// Up to three covers, one behind the other.
private struct CoverStack: View {
    let books: [BookSummary]
    let client: ABSClient
    let size: CGFloat

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if books.isEmpty {
                RoundedRectangle(cornerRadius: size > 100 ? 12 : 6).fill(.quaternary)
                    .overlay { Image(systemName: "books.vertical").foregroundStyle(.secondary) }
            }
            let step = size * 0.1, side = size - step * CGFloat(max(0, books.count - 1))
            ForEach(Array(books.enumerated()).reversed(), id: \.element.id) { place, book in
                CoverView(bookID: book.id, client: client, size: side)
                    .overlay { RoundedRectangle(cornerRadius: side > 100 ? 12 : 6).stroke(.background, lineWidth: size > 100 ? 2 : 1) }
                    .offset(x: step * CGFloat(place), y: -step * CGFloat(place))
            }
        }
        .frame(width: size, height: size, alignment: .bottomLeading)
        .accessibilityHidden(true)
    }
}

/// An author's photo from the server, or their initials.
struct AuthorFace: View {
    let name: String
    let photoID: String?
    let client: ABSClient
    let size: CGFloat
    @Environment(\.displayScale) private var scale
    @State private var photo: PlatformImage?

    private var initials: String {
        let words = name.split(separator: " ").compactMap(\.first)
        return String([words.first, words.count > 1 ? words.last : nil].compactMap { $0 })
    }

    var body: some View {
        Group {
            if let photo {
                // A photo is often taller than wide, with the face above its middle.
                Image(platform: photo).resizable().scaledToFill().frame(width: size, height: size, alignment: .top)
            } else {
                Circle().fill(.quaternary)
                    .overlay { Text(initials).font(.system(size: size * 0.34, weight: .medium)).foregroundStyle(.secondary) }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
        .task(id: photoID) {
            photo = nil
            if let photoID { photo = await CoverStore.shared.photo(ofAuthor: photoID, pixels: Int(size * scale), client: client) }
        }
    }
}

/// A series, person or list in a list.
struct ShelfRow: View {
    let picture: ShelfPicture
    let name: String
    let detail: String
    var isChosen = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            RowStack {
                picture
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .background(isChosen ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12).inset(by: -8))
    }
}

/// "1 book", "12 books".
func bookCount(_ count: Int) -> String { count == 1 ? "1 book" : "\(count) books" }
