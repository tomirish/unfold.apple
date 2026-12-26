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
    let open: () -> Void
    @State private var isOpening = false

    private var isLoaded: Bool { player.session?.libraryItemId == book.id }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isLoaded ? "Open Now Playing" : "Show Book")
            .accessibilityValue("\(book.title), \(detail)")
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
