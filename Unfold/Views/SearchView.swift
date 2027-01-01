import SwiftUI
import UnfoldKit

/// One field over the whole library, or what is on this device when it can't load. The answers come in
/// groups: an author on top with their series and books below, then the narrators.
/// It stands in the place of the page until it is cancelled, on the Mac until nothing is in the field.
struct SearchView: View {
    static let prompt = "Books, series, authors, narrators"
    @Bindable var browse: BrowseModel
    let tools: LibraryTools
    #if os(iOS)
    /// What was opened from it, which lies beside it on a wide screen.
    let stops: [LibraryStop]
    let close: () -> Void
    @FocusState private var isTyping: Bool
    #endif
    /// The groups shown in full.
    @State private var opened: Set<String> = []

    private var isBlank: Bool { browse.query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let _ = Redraws.count("SearchView")
        VStack(spacing: 0) {
            #if os(iOS)
            field
            #endif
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
            // With nothing in it, it is as narrow as nothing, and so was what lies over it.
            .frame(maxWidth: .infinity)
            .overlay {
                if isBlank {
                    ContentUnavailableView("Search Your Library", systemImage: "magnifyingglass",
                                           description: Text("Find books, series, authors and narrators."))
                } else if browse.finds.isEmpty, !browse.isLooking {
                    ContentUnavailableView.search(text: browse.query)
                }
            }
        }
        #if os(iOS)
        // Back from a book, what was found is there, and no keyboard over it.
        .onAppear { if isBlank { isTyping = true } }
        // Beside a page the field stays on the screen, and would keep the keyboard over what was opened.
        .onChange(of: stops) { isTyping = false }
        #endif
        .onChange(of: browse.query) { opened = [] }
    }

    #if os(iOS)
    /// Not the system's: that one lives in a bar, and the page has none. The Mac's is in its toolbar.
    private var field: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(Self.prompt, text: $browse.query)
                    .plainEntry()
                    .submitLabel(.search)
                    .focused($isTyping)
                    .accessibilityLabel("Search")
                    .accessibilityAddTraits(.isSearchField)
                if !browse.query.isEmpty {
                    Button("Clear text", systemImage: "xmark.circle.fill") {
                        browse.query = ""
                        isTyping = true
                    }
                    .labelStyle(.iconOnly).foregroundStyle(.secondary).buttonStyle(.plain)
                    .frame(width: 32, height: 44).contentShape(.rect)
                }
            }
            .searchFieldShape()
            Button("Cancel") {
                browse.query = ""
                close()
            }
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }
    #endif

    private func shelves(_ title: String, _ shelves: [Shelf]) -> some View {
        group(title, shelves, first: 4) { shelf in
            ShelfRow(picture: ShelfPicture(shelf: shelf, client: tools.client, size: 56), name: shelf.name, detail: bookCount(shelf.count)) {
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

extension View {
    /// The field, and the button on the page that looks like it.
    func searchFieldShape() -> some View {
        padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: .capsule)
            .contentShape(.capsule)
    }
}
