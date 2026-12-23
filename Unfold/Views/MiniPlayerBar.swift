import SwiftUI
import UnfoldKit

/// The bar at the bottom while a book is loaded. Tap it for Now Playing.
struct MiniPlayerBar: View {
    let player: Player
    let client: ABSClient
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    if let id = player.session?.libraryItemId { CoverView(bookID: id, client: client, size: 44) }
                    Text(player.session?.displayTitle ?? "").font(.headline).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Now Playing")
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                Task { await player.toggle() }
            }
            .labelStyle(.iconOnly)
            .font(.title2)
            .frame(width: 44, height: 44)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
