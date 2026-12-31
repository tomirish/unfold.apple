import SwiftUI
import UnfoldKit

/// The covers of a series as one strip. It opens at the book the button plays. A view of its own: it follows the places.
struct SeriesStrip: View {
    let shelf: Shelf
    let tools: LibraryTools
    let place: StripPlace

    var body: some View {
        CoverStrip(books: shelf.entries.map(\.book), client: tools.client, next: shelf.nextIndex(in: tools.library.progress), place: place) { tools.open(.book($0)) }
    }
}

extension Shelf {
    /// The place in the series of the book its button plays.
    func nextIndex(in places: [String: MediaProgress]) -> Int {
        let id = next(in: places)?.book.id
        return entries.firstIndex { $0.id == id } ?? 0
    }
}
