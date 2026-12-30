import SwiftUI
import UnfoldKit

/// One field over the whole library, or what is on this device when it can't load. The answers come in
/// groups: an author on top with their series and books below, then the narrators.
struct SearchView: View {
    let library: LibraryModel
    @Bindable var browse: BrowseModel
    let player: Player
    let client: ABSClient
    @Bindable var navigation: Navigation
    let openPlayer: () -> Void
    /// The groups shown in full.
    @State private var opened: Set<String> = []

    private var isBlank: Bool { browse.query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let _ = Redraws.count("SearchView")
        NavigationStack(path: $navigation.searchPath) {
            ScrollView {
                if !isBlank {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        shelves("Authors", browse.finds.authors)
                        shelves("Series", browse.finds.series)
                        group("Books", browse.finds.books, first: 20) { LibraryRow(book: $0, tools: tools) }
                        shelves("Narrators", browse.finds.narrators)
                    }
                    .padding(.horizontal)
                    .padding(.bottom)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .overlay {
                if isBlank {
                    ContentUnavailableView("Search Your Library", systemImage: "magnifyingglass",
                                           description: Text("Find books, series, authors and narrators."))
                } else if browse.finds.isEmpty, !browse.isLooking {
                    ContentUnavailableView.search(text: browse.query)
                }
            }
            .navigationTitle("Search")
            .toolbarTitleDisplayMode(.inlineLarge)
            .navigationDestination(for: LibraryStop.self) { LibraryStopPage(stop: $0, tools: tools, path: $navigation.searchPath, openPlayer: openPlayer) }
            // Always shown: left to the system, a folded Duo has no field from the second visit on.
            .searchable(text: $browse.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Books, series, authors, narrators")
            .onChange(of: browse.query) { opened = [] }
        }
    }

    private var tools: LibraryTools {
        LibraryTools(library: library, browse: browse, player: player, client: client) { navigation.searchPath.append($0) }
    }

    private func shelves(_ title: String, _ shelves: [Shelf]) -> some View {
        group(title, shelves, first: 4) { shelf in
            ShelfRow(picture: ShelfPicture(shelf: shelf, client: client, size: 56), name: shelf.name, detail: bookCount(shelf.count)) {
                tools.open(.shelf(shelf.id))
            }
        }
    }

    /// The best of a group, and the rest with a tap: one letter finds hundreds.
    @ViewBuilder private func group<Thing: Identifiable>(_ title: String, _ things: [Thing], first: Int,
                                                         @ViewBuilder row: @escaping (Thing) -> some View) -> some View {
        if !things.isEmpty {
            Text(title).font(.title3.bold()).padding(.top, 16).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            ForEach(opened.contains(title) ? things : Array(things.prefix(first))) { thing in
                row(thing)
                Divider()
            }
            if things.count > first, !opened.contains(title) {
                Button("Show All \(things.count) \(title)") { opened.insert(title) }
                    .font(.subheadline).buttonStyle(.borderless).padding(.vertical, 12)
            }
        }
    }
}
