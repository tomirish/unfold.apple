import SwiftUI
import UnfoldKit

/// A row side by side. At the largest text one below the other, where a long word would not fit on a
/// line and be broken in two.
struct RowStack<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: spacing))
        layout { content() }
    }
}

/// A book's cover, fetched with the token. Decorative: the title is always beside it.
struct CoverView: View {
    let bookID: String
    let client: ABSClient
    let size: CGFloat
    /// Nil rounds it as its size asks for.
    var corner: CGFloat?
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
        .clipShape(RoundedRectangle(cornerRadius: corner ?? (size > 100 ? 12 : 6)))
        .accessibilityHidden(true)
        .onChange(of: bookID) { image = nil }
        // Again when it grows past the picture it has, which stays until the sharper one is there.
        .task(id: Wanted(bookID: bookID, pixels: CoverStore.bucket(Int(size * scale)))) {
            if let found = await CoverStore.shared.image(for: bookID, pixels: Int(size * scale), client: client, saved: store) {
                image = found
            }
        }
    }

    private struct Wanted: Equatable {
        let bookID: String
        let pixels: Int
    }
}
