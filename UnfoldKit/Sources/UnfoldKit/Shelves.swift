import Foundation

/// The names a library knows. The book list writes a book's authors, narrators and series in one line
/// each, with commas between, and a name can have a comma too: these tell where one name ends.
struct LibraryNames: Decodable, Sendable, Equatable {
    var authors: Set<String> = []
    var narrators: Set<String> = []
    var series: Set<String> = []

    init(authors: Set<String> = [], narrators: Set<String> = [], series: Set<String> = []) {
        self.authors = authors
        self.narrators = narrators
        self.series = series
    }

    private enum CodingKeys: String, CodingKey { case authors, narrators, series }
    private struct Named: Decodable { let name: String }

    init(from decoder: any Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        authors = Set(try all.decode([Lenient<Named>].self, forKey: .authors).compactMap { $0.value?.name })
        narrators = Set(try all.decode([Lenient<String>].self, forKey: .narrators).compactMap(\.value))
        series = Set(try all.decode([Lenient<Named>].self, forKey: .series).compactMap { $0.value?.name })
    }

    /// The names in one line. A name nobody knows is what stands between two commas.
    static func split(_ line: String, known: Set<String>) -> [String] {
        var names: [String] = []
        let parts = line.components(separatedBy: ", ")
        var next = 0
        while next < parts.count {
            let end = (next + 1...parts.count).last { known.contains(parts[next..<$0].joined(separator: ", ")) } ?? next + 1
            let name = parts[next..<end].joined(separator: ", ").trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !names.contains(name) { names.append(name) }
            next = end
        }
        return names
    }

    /// Who reads a book, for its row in a list: two by name, and of more the first, who reads the most of
    /// it as a rule. Nil when the server names nobody.
    static func readBy(_ line: String, known: Set<String>) -> String? {
        let names = split(line, known: known)
        guard let first = names.first else { return nil }
        return "Read by " + (names.count > 2 ? "\(first) and \(names.count - 1) others" : names.joined(separator: ", "))
    }

    /// The series in one line, "Dune #1, Tales of Dune", each with the book's number in it. A number is
    /// any text the owner typed: "1.5", "1-3", "1, 2".
    static func splitSeries(_ line: String, known: Set<String>) -> [(name: String, number: String?)] {
        func read(_ text: String) -> (name: String, number: String?) {
            guard !known.contains(text), let mark = text.range(of: " #", options: .backwards) else { return (text, nil) }
            let number = text[mark.upperBound...].trimmingCharacters(in: .whitespaces)
            return (String(text[..<mark.lowerBound]), number.isEmpty ? nil : number)
        }
        var found: [(name: String, number: String?)] = []
        let parts = line.components(separatedBy: ", ")
        var next = 0
        while next < parts.count {
            let end = (next + 1...parts.count).last { end in
                let (name, number) = read(parts[next..<end].joined(separator: ", "))
                return known.contains(name) && number?.contains(", ") != true
            }
            let text = parts[next..<(end ?? next + 1)].joined(separator: ", ")
            if end == nil, let number = found.last?.number, text.wholeMatch(of: /[\d.]+(\s*[-–]\s*[\d.]+)?/) != nil {
                found[found.count - 1].number = "\(number), \(text)"
            } else if case let entry = read(text), !entry.name.isEmpty, !found.contains(where: { $0.name == entry.name }) {
                found.append(entry)
            }
            next = end ?? next + 1
        }
        return found
    }
}

/// An author as the server lists them.
struct Author: Decodable, Sendable, Equatable {
    let id: String
    let name: String
    let hasPhoto: Bool

    init(id: String, name: String, hasPhoto: Bool) {
        self.id = id
        self.name = name
        self.hasPhoto = hasPhoto
    }

    private enum CodingKeys: String, CodingKey { case id, name, imagePath }

    init(from decoder: any Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        id = try all.decode(String.self, forKey: .id)
        name = try all.decode(String.self, forKey: .name)
        hasPhoto = try all.decodeIfPresent(String.self, forKey: .imagePath)?.isEmpty == false
    }
}

/// Books that belong together: a series, or everything by one author or narrator.
public struct Shelf: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case series, author, narrator
    }

    public struct Entry: Sendable, Equatable, Identifiable {
        public let book: BookSummary
        /// The series this book stands in here, and its number as the owner wrote it.
        public let series: String?
        public let number: String?
        /// The number read, once: sorting asks for it again and again.
        let place: SeriesNumber?
        public var id: String { book.id }

        init(book: BookSummary, series: String?, number: String?) {
            self.book = book
            self.series = series
            self.number = number
            place = number.flatMap(SeriesNumber.init)
        }
    }

    /// The books of one series in their order, or, with no series, the rest by title.
    public struct Group: Sendable, Equatable, Identifiable {
        public let series: String?
        public let entries: [Entry]
        public var id: String { series ?? "" }
    }

    public let kind: Kind
    public let name: String
    public let groups: [Group]
    /// The author to ask the server a photo of. Nil when it has none.
    public let photoID: String?

    public var id: String { Self.id(kind, name) }
    public static func id(_ kind: Kind, _ name: String) -> String { "\(kind.rawValue) \(name)" }
    public var entries: [Entry] { groups.flatMap(\.entries) }
    public var count: Int { groups.reduce(0) { $0 + $1.entries.count } }

    /// Up to three books whose covers stand for the shelf, from different series where it can be.
    public var covers: [BookSummary] {
        let first = groups.compactMap { $0.entries.first { $0.book.hasCover }?.book }
        let rest = entries.map(\.book).filter { book in book.hasCover && !first.contains { $0.id == book.id } }
        return Array((first + rest).prefix(3))
    }
}

/// The order of names in the listener's language, worked out once. After that two names are compared by
/// their numbers here.
private struct NameOrder {
    private let ranks: [String: Int]

    init(_ names: some Sequence<String>) {
        let sorted = Set(names).sorted {
            let order = $0.localizedStandardCompare($1)
            return order == .orderedSame ? $0 < $1 : order == .orderedAscending
        }
        ranks = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1, $0) })
    }

    func sort<Value>(_ values: [Value], by name: (Value) -> String) -> [Value] {
        values.map { (value: $0, rank: ranks[name($0)] ?? .max) }.sorted { $0.rank < $1.rank }.map(\.value)
    }

    /// By number in the series, then the books without one, by title.
    func sortSeries(_ entries: [Shelf.Entry]) -> [Shelf.Entry] {
        entries.map { entry in
            let place = entry.place
            return (entry: entry, key: (place?.first ?? .infinity, place?.last ?? .infinity, ranks[entry.book.title] ?? .max))
        }.sorted { $0.key < $1.key }.map(\.entry)
    }
}

// MARK: Where the listener is in a series

extension Shelf {
    /// The book the one button of a series plays.
    public enum Next: Sendable, Equatable {
        /// Nothing in the series was heard yet.
        case start(BookSummary)
        case carryOn(BookSummary)
        /// All of it was heard.
        case again(BookSummary)

        public var book: BookSummary {
            switch self {
            case .start(let book), .carryOn(let book), .again(let book): book
            }
        }
    }

    public func finished(in places: [String: MediaProgress]) -> Int {
        entries.count { places[$0.id]?.isFinished == true }
    }

    /// The one that follows a book by the rule of Up Next.
    func book(after id: String, isAgain: Bool = false, in places: [String: MediaProgress]) -> BookSummary? {
        let books = entries.map { SeriesBook(book: UpNextBook($0.book), number: $0.place) }
        let after = SeriesOrder.following(id, in: books, isAgain: isAgain, place: { places[$0] }).first
        return after.flatMap { after in entries.first { $0.id == after.id }?.book }
    }

    /// The book heard last, or the one after it when that is finished, by the rule of Up Next. With
    /// nothing after it, the first one not heard. Nil when none of the books can play.
    public func next(in places: [String: MediaProgress]) -> Next? {
        let playable = entries.filter(\.book.isPlayable)
        guard let first = playable.first?.book else { return nil }
        func isBegun(_ entry: Entry) -> Bool { places[entry.id].map { $0.isFinished || $0.currentTime > 0 } ?? false }
        func heardAt(_ entry: Entry) -> Double { places[entry.id]?.lastUpdate ?? 0 }
        // Books marked finished together have the same time: the later one in the series counts.
        guard let last = entries.filter(isBegun).reduce(nil, { best, entry in
            best.map { heardAt($0) > heardAt(entry) } == true ? best : entry
        }) else { return .start(first) }

        if places[last.id]?.isFinished != true, last.book.isPlayable { return .carryOn(last.book) }
        if let after = book(after: last.id, in: places) { return .carryOn(after) }

        // A second edition of a book that was heard is not one still to hear.
        let done = entries.filter { places[$0.id]?.isFinished == true }.compactMap(\.place)
        let left = playable.first { entry in
            places[entry.id]?.isFinished != true
                && !done.contains { heard in entry.place.map { heard.first <= $0.first && $0.last <= heard.last } ?? false }
        }
        return left.map { .carryOn($0.book) } ?? .again(first)
    }
}

/// The line of a series that plays its next book: what it says, and what a tap does.
public struct NextLine: Sendable, Equatable {
    public enum Tap: Sendable, Equatable { case play, pause, askFirst }

    /// "Next", before the title.
    public let word: String
    public let title: String
    /// What is left of the book. Nil when nobody knows its length.
    public let time: String?
    /// For VoiceOver: what a tap does, and with which book.
    public let spoken: String
    public let tap: Tap

    public init(_ next: Shelf.Next, place: MediaProgress?, speed: Double, isPlaying: Bool) {
        let book = next.book, isFinished = place?.isFinished == true, isBegun = !isFinished && (place?.currentTime ?? 0) > 0
        title = book.title
        time = isFinished ? "From the beginning" : book.duration > 0 ? DurationText.left(duration: book.duration, progress: place, speed: speed) : nil
        let left = isFinished || book.duration <= 0 ? "" : ", \(DurationText.spoken((book.duration - (place?.currentTime ?? 0)) / (isBegun ? speed : 1))) left"
        if isPlaying {
            (word, spoken, tap) = ("Now Playing", "Pause \(book.title)\(left)", .pause)
            return
        }
        switch next {
        case .start: (word, spoken, tap) = ("Start", "Play \(book.title), the start of the series\(left)", .play)
        case .carryOn where isBegun: (word, spoken, tap) = ("Carry On", "Carry on with \(book.title)\(left)", .play)
        case .carryOn: (word, spoken, tap) = ("Next", "Play \(book.title), next in the series\(left)", .play)
        case .again: (word, spoken, tap) = ("Listen Again", "Listen to the series again, from the beginning of \(book.title)", .askFirst)
        }
    }
}

extension UpNextBook {
    init(_ book: BookSummary) {
        self.init(id: book.id, title: book.title, author: book.author, duration: book.duration,
                  seriesName: book.seriesName, isPlayable: book.isPlayable)
    }
}

// MARK: A whole series in figures

extension Shelf {
    public struct Figures: Sendable, Equatable {
        public var finished = 0
        /// In seconds. A finished book was listened to from end to end.
        public var length = 0.0
        public var listened = 0.0
        /// What the listener still takes for the rest, each book at its own speed.
        public var left = 0.0
        /// The books whose length nobody knows. They are not in the times.
        public var withoutLength = 0

        /// What the line of pieces means, for VoiceOver.
        public func spoken(of count: Int) -> String {
            let books = "\(finished) of \(count) finished"
            return length > 0 ? "\(books), \(DurationText.spoken(listened)) listened, \(DurationText.spoken(left)) left" : books
        }
    }

    /// Who wrote the series, its books and hours, whole ones: "Several authors · 6 books, 2 finished · 78 h".
    public func facts(in places: [String: MediaProgress]) -> String {
        let sum = figures(in: places)
        let books = count == 1 ? "1 book" : "\(count) books"
        let finished = sum.finished == 0 ? "" : count == 1 ? ", finished" : sum.finished == count ? ", all finished" : ", \(sum.finished) finished"
        let hours = sum.length < 3600 ? DurationText.short(sum.length) : "\(Int((sum.length / 3600).rounded())) h"
        return [authorLine, books + finished, sum.length > 0 ? hours : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The authors as the book list writes them, so a book by two is of another author line.
    public var authorLines: [String] {
        entries.reduce(into: []) { if !$0.contains($1.book.author) { $0.append($1.book.author) } }
    }

    private var authorLine: String { authorLines.count > 2 ? "Several authors" : authorLines.filter { !$0.isEmpty }.joined(separator: ", ") }

    /// `speed` tells how fast a book is heard, for the time that is left.
    public func figures(in places: [String: MediaProgress], speed: (String) -> Double = { _ in 1 }) -> Figures {
        entries.reduce(into: Figures()) { sum, entry in
            let place = places[entry.id], length = entry.book.duration
            if place?.isFinished == true { sum.finished += 1 }
            guard length > 0 else {
                sum.withoutLength += 1
                return
            }
            sum.length += length
            let listened = place.map { $0.isFinished ? length : min(max(0, $0.currentTime), length) } ?? 0
            sum.listened += listened
            sum.left += (length - listened) / speed(entry.id)
        }
    }

    /// A book's piece of the line that stands for the whole series.
    public struct Piece: Sendable, Equatable {
        /// In seconds. A book of unknown length gets as much as the others have on average.
        public let length: Double
        /// 0 to 1.
        public let heard: Double
    }

    public func pieces(in places: [String: MediaProgress]) -> [Piece] {
        let known = entries.map(\.book.duration).filter { $0 > 0 }
        let usual = known.isEmpty ? 1 : known.reduce(0, +) / Double(known.count)
        return entries.map { entry in
            let place = places[entry.id], length = entry.book.duration
            let heard = place?.isFinished == true ? 1 : length > 0 ? min(max(0, (place?.currentTime ?? 0) / length), 1) : 0
            return Piece(length: length > 0 ? length : usual, heard: heard)
        }
    }

    /// Where the pieces are on a line this wide, with a gap between them that gets smaller when there are
    /// many. Even a short story is wide enough to be seen.
    public static func spans(of pieces: [Piece], width: CGFloat) -> [(x: CGFloat, width: CGFloat)] {
        let count = CGFloat(pieces.count), all = pieces.reduce(0) { $0 + $1.length }
        guard all > 0, width > 0 else { return [] }
        let gap = min(3, width / count / 3), room = width - gap * (count - 1)
        let least = min(2, room / count / 2), rest = room - least * count
        var x: CGFloat = 0
        return pieces.map { piece in
            let span = (x: x, width: least + rest * CGFloat(piece.length / all))
            x += span.width + gap
            return span
        }
    }

    /// The place in the series a finger on that line points at: half way between two books where one piece
    /// ends and the next begins.
    public static func place(at x: CGFloat, on spans: [(x: CGFloat, width: CGFloat)]) -> CGFloat {
        guard let index = spans.lastIndex(where: { $0.x <= x }), spans[index].width > 0 else { return 0 }
        let along = min((x - spans[index].x) / spans[index].width, 1) - 0.5
        return min(max(0, CGFloat(index) + along), CGFloat(spans.count - 1))
    }
}

// MARK: All the shelves of a library

/// The series, authors and narrators of a list of books, each by name. Worked out here from the books
/// themselves: the server would need a request for every author and narrator to say which are theirs.
struct Shelves: Sendable {
    private(set) var series: [Shelf]
    private(set) var authors: [Shelf]
    private(set) var narrators: [Shelf]
    /// The series of each book with its number there, in the order the server names them.
    let places: [String: [Shelf.Entry]]

    /// The same with the most books first, and by name among those with as many.
    var byCount: Shelves {
        func sorted(_ byName: [Shelf]) -> [Shelf] {
            byName.enumerated().map { (shelf: $1, count: $1.count, index: $0) }
                .sorted { ($1.count, $0.index) < ($0.count, $1.index) }
                .map(\.shelf)
        }
        var all = self
        all.series = sorted(series)
        all.authors = sorted(authors)
        all.narrators = sorted(narrators)
        return all
    }

    init(books: [BookSummary], names: LibraryNames, authors listed: [Author]) {
        var bySeries: [String: [Shelf.Entry]] = [:]
        var byAuthor: [String: [BookSummary]] = [:]
        var byNarrator: [String: [BookSummary]] = [:]
        var places: [String: [Shelf.Entry]] = [:]
        for book in books {
            let entries = LibraryNames.splitSeries(book.seriesName, known: names.series).map {
                Shelf.Entry(book: book, series: $0.name, number: $0.number)
            }
            places[book.id] = entries
            for entry in entries { bySeries[entry.series ?? "", default: []].append(entry) }
            for name in LibraryNames.split(book.author, known: names.authors) { byAuthor[name, default: []].append(book) }
            for name in LibraryNames.split(book.narrator, known: names.narrators) { byNarrator[name, default: []].append(book) }
        }
        let photos = Dictionary(listed.filter(\.hasPhoto).map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })

        let titles = NameOrder(books.map(\.title)), seriesNames = NameOrder(bySeries.keys)

        func people(_ kind: Shelf.Kind, _ books: [String: [BookSummary]]) -> [Shelf] {
            NameOrder(books.keys).sort(books.map { name, books in
                Shelf(kind: kind, name: name, groups: Self.groups(of: books, places: places, titles: titles, seriesNames: seriesNames),
                      photoID: kind == .author ? photos[name] : nil)
            }, by: \.name)
        }
        series = seriesNames.sort(bySeries.map { name, entries in
            Shelf(kind: .series, name: name, groups: [Shelf.Group(series: name, entries: titles.sortSeries(entries))], photoID: nil)
        }, by: \.name)
        self.places = places
        authors = people(.author, byAuthor)
        narrators = people(.narrator, byNarrator)
    }

    /// One person's books by series, and last the others: books in no series, or alone in theirs here.
    /// A book in several series stands once, in the one with the most of these books.
    private static func groups(of books: [BookSummary], places: [String: [Shelf.Entry]], titles: NameOrder,
                               seriesNames: NameOrder) -> [Shelf.Group] {
        let counts = books.flatMap { places[$0.id] ?? [] }.reduce(into: [String: Int]()) { $0[$1.series ?? "", default: 0] += 1 }
        let entries = books.map { book -> Shelf.Entry in
            var home: Shelf.Entry?
            for entry in places[book.id] ?? [] where counts[entry.series ?? ""] ?? 0 > home.flatMap({ counts[$0.series ?? ""] }) ?? 0 {
                home = entry
            }
            return home ?? Shelf.Entry(book: book, series: nil, number: nil)
        }
        let homes = Dictionary(grouping: entries) { $0.series ?? "" }
        let together = homes.filter { !$0.key.isEmpty && $0.value.count > 1 }
        let others = titles.sort(homes.filter { together[$0.key] == nil }.values.flatMap { $0 }, by: \.book.title)
        return seriesNames.sort(Array(together), by: \.key)
            .map { Shelf.Group(series: $0.key, entries: titles.sortSeries($0.value)) }
            + (others.isEmpty ? [] : [Shelf.Group(series: nil, entries: others)])
    }
}
