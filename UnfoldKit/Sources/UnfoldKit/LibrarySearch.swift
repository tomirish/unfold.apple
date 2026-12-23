import Foundation

/// What a search found, in the groups the screen shows them in, the best match first in each.
public struct LibraryFinds: Sendable, Equatable {
    public var books: [BookSummary] = []
    public var series: [Shelf] = []
    public var authors: [Shelf] = []
    public var narrators: [Shelf] = []

    public var isEmpty: Bool { books.isEmpty && series.isEmpty && authors.isEmpty && narrators.isEmpty }
}

/// One search over the books, series, authors and narrators of a library. It runs on the device, so it
/// follows each letter typed and works on the downloads with no connection.
struct LibrarySearch: Sendable {
    private struct Item<Value: Sendable>: Sendable {
        let value: Value
        let name: String
        /// Everything a word may be found in, the name included.
        let text: String
    }

    private let books: [Item<BookSummary>]
    private let series: [Item<Shelf>]
    private let authors: [Item<Shelf>]
    private let narrators: [Item<Shelf>]

    init(books: [BookSummary], shelves: Shelves) {
        self.books = books.map { book in
            Item(value: book, name: Self.plain(book.title),
                 text: Self.plain([book.title, book.author, book.narrator, book.seriesName].joined(separator: " ")))
        }
        func items(_ shelves: [Shelf]) -> [Item<Shelf>] {
            shelves.map { shelf in
                let name = Self.plain(shelf.name)
                return Item(value: shelf, name: name, text: name)
            }
        }
        series = items(shelves.series)
        authors = items(shelves.authors)
        narrators = items(shelves.narrators)
    }

    func find(_ query: String) -> LibraryFinds {
        let typed = Self.plain(query)
        guard !typed.isEmpty else { return LibraryFinds() }
        return LibraryFinds(books: Self.matches(books, typed), series: Self.matches(series, typed),
                            authors: Self.matches(authors, typed), narrators: Self.matches(narrators, typed))
    }

    /// Every word typed must be there, one of them at least in the name: "dune herbert" finds the book,
    /// and "herbert" alone the author, not each book again. First the names that begin with what was
    /// typed, then those with words that do.
    private static func matches<Value>(_ items: [Item<Value>], _ typed: String) -> [Value] {
        let words = typed.split(separator: " ")
        func rank(_ item: Item<Value>) -> Int? {
            guard words.allSatisfy({ item.text.contains($0) }), words.contains(where: { item.name.contains($0) }) else { return nil }
            if item.name.hasPrefix(typed) { return 0 }
            return words.allSatisfy { (" " + item.name).contains(" " + $0) } ? 1 : 2
        }
        return items.enumerated().compactMap { index, item in rank(item).map { (value: item.value, rank: $0, index: index) } }
            .sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }
            .map(\.value)
    }

    /// Without accents, capitals and signs, so "rc bray" finds "R.C. Bray".
    static func plain(_ text: String) -> String {
        var plain = ""
        for character in text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) {
            if character.isLetter || character.isNumber {
                plain.append(character)
            } else if !".'’".contains(character), !plain.isEmpty, plain.last != " " {
                plain.append(" ")
            }
        }
        return plain.last == " " ? String(plain.dropLast()) : plain
    }
}
