import SwiftUI
import UnfoldKit

/// A book's cover, fetched with the token. Decorative: the title is always beside it.
struct CoverView: View {
    let bookID: String
    let client: ABSClient
    let size: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
                    .overlay { Image(systemName: "book.closed").foregroundStyle(.secondary) }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size > 100 ? 12 : 6))
        .accessibilityHidden(true)
        .task(id: bookID) {
            let pixels = Int(size * 3)
            if let data = try? await client.cover(of: bookID, width: pixels) { image = UIImage(data: data) }
        }
    }
}
