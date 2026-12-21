import SwiftUI
import UnfoldKit

/// A book's cover, fetched with the token. Decorative: the title is always beside it.
struct CoverView: View {
    let bookID: String
    let client: ABSClient
    let size: CGFloat
    @Environment(\.downloadStore) private var store
    @Environment(\.displayScale) private var scale
    @State private var image: PlatformImage?

    var body: some View {
        Group {
            if let image {
                Image(platform: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
                    .overlay { Image(systemName: "book.closed").foregroundStyle(.secondary) }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size > 100 ? 12 : 6))
        .accessibilityHidden(true)
        .task(id: bookID) {
            image = await CoverStore.shared.image(for: bookID, pixels: Int(size * scale), client: client, saved: store)
        }
    }
}
