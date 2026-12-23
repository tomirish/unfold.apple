import Foundation

/// What a search found, in the order the screen shows the groups, the best match first in each. An
/// author stands on top, and below come their series and books, after those found by their own name.
public struct LibraryFinds: Sendable, Equatable {
    public var authors: [Shelf] = []
    public var series: [Shelf] = []
    public var books: [BookSummary] = []
    public var narrators: [Shelf] = []

    public var isEmpty: Bool { books.isEmpty && series.isEmpty && authors.isEmpty && narrators.isEmpty }
}

/// One search over the books, series, authors and narrators of a library. It runs on the device, so it
/// follows each letter typed and works on the downloads with no connection.
struct LibrarySearch: Sendable {
    private struct Item<Value: Sendable>: Sendable {
        let value: Value
        /// The name with a space before it, so that a space and a word find where a word begins.
        let name: [UInt8]
        /// Everything a word may be found in, the name included.
        let text: [UInt8]
    }

    /// How well a name fits what was typed.
    private enum Rank: Int {
        /// It begins with it, words in it do, or it only holds it.
        case begins, words, holds
    }

    private let books: [Item<BookSummary>]
    private let series: [Item<Shelf>]
    private let authors: [Item<Shelf>]
    private let narrators: [Item<Shelf>]
    private let seriesNamed: [String: Shelf]

    init(books: [BookSummary], shelves: Shelves) {
        self.books = books.map { book in
            Item(value: book, name: Self.bytes(" " + Self.plain(book.title)),
                 text: Self.bytes(Self.plain([book.title, book.author, book.narrator, book.seriesName].joined(separator: " "))))
        }
        func items(_ shelves: [Shelf]) -> [Item<Shelf>] {
            shelves.map { shelf in
                let name = Self.bytes(" " + Self.plain(shelf.name))
                return Item(value: shelf, name: name, text: name)
            }
        }
        series = items(shelves.series)
        authors = items(shelves.authors)
        narrators = items(shelves.narrators)
        seriesNamed = Dictionary(shelves.series.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func find(_ query: String) -> LibraryFinds {
        let typed = Self.plain(query)
        guard !typed.isEmpty else { return LibraryFinds() }
        let authors = Self.matches(self.authors, typed)
        var finds = LibraryFinds(authors: authors.map(\.value), series: Self.matches(series, typed).map(\.value),
                                 books: Self.matches(books, typed).map(\.value), narrators: Self.matches(narrators, typed).map(\.value))
        // One or two letters begin the name of half the authors, and letters inside a name mean little.
        let meant = typed.count > 2 ? authors.filter { $0.rank != .holds }.map(\.value) : []
        var seriesThere = Set(finds.series.map(\.id)), booksThere = Set(finds.books.map(\.id))
        for group in meant.flatMap(\.groups) {
            if let shelf = group.series.flatMap({ seriesNamed[$0] }), seriesThere.insert(shelf.id).inserted { finds.series.append(shelf) }
            finds.books += group.entries.map(\.book).filter { booksThere.insert($0.id).inserted }
        }
        return finds
    }

    /// Every word typed must be there, one of them at least in the name: "dune herbert" finds the book
    /// by its name, and "herbert" alone only the author. First the names that begin with what was typed,
    /// then those with words that do.
    private static func matches<Value>(_ items: [Item<Value>], _ typed: String) -> [(value: Value, rank: Rank)] {
        let words = typed.split(separator: " ").map { bytes($0) }, beginnings = words.map { [32] + $0 }, whole = bytes(" " + typed)
        func rank(_ item: Item<Value>) -> Rank? {
            guard words.allSatisfy({ holds(item.text, $0) }), words.contains(where: { holds(item.name, $0) }) else { return nil }
            if item.name.starts(with: whole) { return .begins }
            return beginnings.allSatisfy { holds(item.name, $0) } ? .words : .holds
        }
        return items.enumerated().compactMap { index, item in rank(item).map { (value: item.value, rank: $0, index: index) } }
            .sorted { ($0.rank.rawValue, $0.index) < ($1.rank.rawValue, $1.index) }
            .map { ($0.value, $0.rank) }
    }

    private static func bytes(_ text: some StringProtocol) -> [UInt8] { Array(text.utf8) }

    private static func holds(_ text: [UInt8], _ word: [UInt8]) -> Bool { memmem(text, text.count, word, word.count) != nil }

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
