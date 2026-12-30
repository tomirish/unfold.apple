import SwiftUI
import UnfoldKit

/// The bar's content, which follows the book each second so that nothing around it has to.
struct CurrentBookBar: View {
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    let open: (String) -> Void

    var body: some View {
        let _ = Redraws.count("CurrentBookBar")
        if let book = CurrentBook(player: player, library: library) {
            MiniPlayerBar(book: book, player: player, client: client) { open(book.id) }
        }
    }
}

/// The current book, just above the tabs: how much is left, the skip back, and Play or Pause. Tap it
/// for Now Playing, or for the page of a book that isn't loaded: only Play starts the sound.
struct MiniPlayerBar: View {
    let book: CurrentBook
    let player: Player
    let client: ABSClient
    /// Nil where the book is only to be heard and there is nowhere to go.
    let open: (() -> Void)?
    @State private var isOpening = false

    private var isLoaded: Bool { player.session?.libraryItemId == book.id }

    var body: some View {
        HStack(spacing: 10) {
            if let open {
                Button(action: open) { about.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isLoaded ? "Open Now Playing" : "Show Book")
                    .accessibilityValue("\(book.title), \(detail)")
            } else {
                about.accessibilityElement(children: .combine)
            }
            HStack(spacing: 0) {
                if isLoaded {
                    SkipButton(player: player, isForward: false)
                        .frame(width: 40, height: 44)
                }
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                    if isLoaded { Task { await player.toggle() } } else { start() }
                }
                .frame(width: 40, height: 44)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .disabled(isOpening)
        // The bar has one height: larger text would be cut off.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var about: some View {
        HStack(spacing: 10) {
            CoverView(bookID: book.id, client: client, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.footnote.weight(.semibold))
                // The bar is clear glass: the system's gray is lost over a bright cover.
                Text(detail).font(.caption2).foregroundStyle(.primary.opacity(0.8)).monospacedDigit()
                ProgressView(value: book.heard).scaleEffect(y: 0.5)
            }
            .lineLimit(1)
        }
    }

    /// What is left, or why Play did nothing.
    private var detail: String { player.failure(of: book.id).map(WidgetBook.short) ?? book.left }

    private func start() {
        isOpening = true
        Task {
            await player.play(book.id)
            isOpening = false
        }
    }
}

/// The book the small bar above the tabs is about: the one loaded, or else the one heard last. Nil
/// before any book was started.
struct CurrentBook: Equatable {
    let id: String
    let title: String
    /// "9 h 55 min left".
    let left: String
    /// How much of the book was heard, 0 to 1.
    let heard: Double

    /// The book the bar is about.
    @MainActor static func id(player: Player, library: LibraryModel) -> String? {
        player.session?.libraryItemId ?? library.continueListening.first?.id
    }

    /// The one the player beside the list shows. A book just heard to its end stays there until another plays.
    @MainActor static func idInPlayer(player: Player, library: LibraryModel) -> String? {
        player.session == nil ? player.finished?.libraryItemId ?? library.continueListening.first?.id : player.session?.libraryItemId
    }

    @MainActor init?(player: Player, library: LibraryModel) {
        guard let id = Self.id(player: player, library: library) else { return nil }
        self.init(id: id, player: player, library: library)
    }

    /// The same of any book in progress. Only the one in the player follows the player's time.
    @MainActor init?(id: String, player: Player, library: LibraryModel) {
        self.id = id
        if let session = player.session, session.libraryItemId == id {
            title = session.displayTitle ?? ""
            left = DurationText.length(player.remainingAtSpeed) + " left"
            heard = min(1, player.elapsed / max(1, player.duration))
        } else if let book = library.continueListening.first(where: { $0.id == id }) {
            title = book.title
            left = library.leftText(for: book)
            heard = min(1, (library.progress[book.id]?.currentTime ?? 0) / max(1, book.duration))
        } else {
            return nil
        }
    }
}
