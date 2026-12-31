import SwiftUI
import UnfoldKit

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
            // On a picture, and as large as its circle at any size of the text.
            .font(.system(size: 11, weight: .bold))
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

/// How much of a book was heard. Said in words beside it.
struct HeardBar: View {
    /// 0 to 1.
    let part: Double

    var body: some View {
        ProgressView(value: min(1, max(0, part))).accessibilityHidden(true)
    }
}
