import SwiftUI
import UnfoldKit

/// The current book, just above the tabs: how much is left, back 15 seconds, and Play or Pause. Tap
/// it for Now Playing; a book that isn't loaded yet starts where it was left.
struct MiniPlayerBar: View {
    let book: CurrentBook
    let player: Player
    let client: ABSClient
    let open: () -> Void
    @State private var isOpening = false

    private var isLoaded: Bool { player.session?.libraryItemId == book.id }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                if isLoaded { open() } else { start(andOpen: true) }
            } label: {
                HStack(spacing: 10) {
                    CoverView(bookID: book.id, client: client, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(book.title).font(.footnote.weight(.semibold))
                        Text(book.left).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        ProgressView(value: book.heard).scaleEffect(y: 0.5)
                    }
                    .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Now Playing")
            .accessibilityValue("\(book.title), \(book.left)")
            HStack(spacing: 0) {
                if isLoaded {
                    Button("Back 15 Seconds", systemImage: "gobackward.15") { player.skip(by: -15) }
                        .frame(width: 40, height: 44)
                }
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                    if isLoaded { Task { await player.toggle() } } else { start(andOpen: false) }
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

    private func start(andOpen opens: Bool) {
        isOpening = true
        Task {
            await player.play(book.id)
            isOpening = false
            if opens, isLoaded { open() }
        }
    }
}
