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
        listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .listRowBackground(Color(.systemBackground))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
            .listSectionSeparator(.hidden, edges: .top)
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

/// How much of a book was heard. Said in words beside it.
struct HeardBar: View {
    /// 0 to 1.
    let part: Double

    var body: some View {
        ProgressView(value: min(1, max(0, part))).accessibilityHidden(true)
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

    var body: some View {
        Button { tools.open(.book(book.id)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Square { CoverView(bookID: book.id, client: tools.client, size: $0) }
                    .overlay(alignment: .bottom) { CoverPlace(book: book, library: tools.library) }
                    .overlay { if isChosen { RoundedRectangle(cornerRadius: 12).stroke(.tint, lineWidth: 3) } }
                Text(book.title).font(.footnote.weight(.medium)).lineLimit(type.isAccessibilitySize ? 4 : 2, reservesSpace: !type.isAccessibilitySize).multilineTextAlignment(.leading)
            }
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .bookMenu(book.id, isPlayable: book.isPlayable, isPDF: book.isPDF)
    }
}

/// On a cover: how far the book was heard, that it is finished, and that it is on this device.
struct CoverPlace: View {
    let book: BookSummary
    let library: LibraryModel
    var saysDownloaded = true

    private var place: MediaProgress? { library.progress[book.id] }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 4) {
                if place?.isFinished == true { finished }
                if saysDownloaded, library.downloadedIDs.contains(book.id) { badge("arrow.down", "Downloaded") }
            }
            if let place, !place.isFinished, place.currentTime > 0 {
                HeardBar(part: place.currentTime / max(1, book.duration))
                    .padding(5)
                    .background(.regularMaterial, in: .capsule)
                    .accessibilityElement()
                    .accessibilityLabel(library.leftText(for: book))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(6)
    }

    /// The ring has the check's color, which reads on every accent: on a cover where the one is lost, the other shows.
    private var finished: some View {
        symbol("checkmark", "Finished")
            .overlay { Circle().strokeBorder(lineWidth: 1.5) }
            .onAccent()
            .background(.tint, in: .circle)
    }

    private func badge(_ name: String, _ label: String) -> some View {
        symbol(name, label).background(.regularMaterial, in: .circle)
    }

    private func symbol(_ name: String, _ label: String) -> some View {
        Image(systemName: name)
            .font(.caption2.bold())
            .frame(width: 22, height: 22)
            .accessibilityLabel(label)
    }
}

/// As high as it is wide, with the side told to what is in it.
struct Square<Content: View>: View {
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit).overlay {
            GeometryReader { content($0.size.width) }
        }
    }
}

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
