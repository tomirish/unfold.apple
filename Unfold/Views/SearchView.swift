import SwiftUI
import UnfoldKit

/// Finds a book by title or author, among everything in the library, or what is on this device when
/// the library can't load.
struct SearchView: View {
    @Environment(AppModel.self) private var app
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    @Bindable var navigation: Navigation
    let openPlayer: () -> Void

    private var books: [BookSummary] {
        library.standsIn(for: app.downloads.downloaded) ? app.downloads.downloaded.map(\.summary) : library.books
    }

    private var found: [BookSummary] { library.matching(books, navigation.query) }

    private var isBlank: Bool { navigation.query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let _ = Redraws.count("SearchView")
        NavigationStack(path: $navigation.searchPath) {
            List(isBlank ? [] : found) { book in
                NavigationLink(value: book.id) {
                    BookRow(book: book, detail: "\(book.author) · \(DurationText.length(book.duration))", client: client,
                            downloaded: library.downloadedIDs.contains(book.id))
                }
            }
            .overlay {
                if isBlank {
                    ContentUnavailableView("Search Your Library", systemImage: "magnifyingglass",
                                           description: Text("Find a book by its title or author."))
                } else if found.isEmpty {
                    ContentUnavailableView.search(text: navigation.query)
                }
            }
            .navigationTitle("Search")
            .navigationDestination(for: String.self) { id in
                BookView(bookID: id, player: player, client: client, openPlayer: openPlayer).id(id)
            }
            .searchable(text: $navigation.query, prompt: "Title or author")
        }
    }
}
