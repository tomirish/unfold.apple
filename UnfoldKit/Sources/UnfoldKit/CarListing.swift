import Foundation

/// What the car shows: short lists a driver can take in at a glance. The CarPlay templates are
/// built from these, so the choices about what goes where are tested here, away from CarPlay.
public struct CarRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
    /// The book whose cover stands for it. Nil for none.
    public let cover: String?

    /// A series, a person or a list.
    public init(id: String, title: String, detail: String, cover: String?) {
        self.id = id
        self.title = title
        self.detail = detail
        self.cover = cover
    }

    init(id: String, title: String, detail: String) { self.init(id: id, title: title, detail: detail, cover: id) }
}

public struct CarSection: Equatable, Sendable {
    public let header: String?
    public let rows: [CarRow]

    public init(header: String?, rows: [CarRow]) {
        self.header = header
        self.rows = rows
    }
}

/// What the rows say of a book: the places, the speeds, and what can play now.
public struct CarFacts {
    let progress: [String: MediaProgress]
    let speed: (String) -> Double
    /// The books that play with no connection.
    let here: Set<String>
    let isOffline: Bool

    public init(progress: [String: MediaProgress], speed: @escaping (String) -> Double, here: Set<String>, isOffline: Bool) {
        self.progress = progress
        self.speed = speed
        self.here = here
        self.isOffline = isOffline
    }

    public func isInProgress(_ id: String) -> Bool { progress[id]?.isBegun ?? false }

    func left(_ id: String, _ duration: Double) -> String { DurationText.left(duration: duration, progress: progress[id], speed: speed(id)) }

    /// How much is left of a book that was begun, and who wrote one that wasn't.
    func row(_ book: BookSummary) -> CarRow {
        let isHeard = isInProgress(book.id) || progress[book.id]?.isFinished == true
        return CarRow(id: book.id, title: book.title, detail: isHeard ? left(book.id, book.duration) : book.author)
    }
}

public enum CarListing {
    /// The lists with a tile in the car: all books, then those the phone shows, in its order. Up Next and New are not among
    /// them, which have places of their own, nor bookmarks, which are not to be read at the wheel.
    public static func tiles(_ layout: ListLayout) -> [ListLayout.List] {
        [.books] + layout.shown.filter { ![.upNext, .new, .bookmarks].contains($0) }
    }

    /// Continue: the book the listener is in with the time left, and what plays after it, in the order it plays. With no
    /// connection a book that is not on the phone says so and keeps its place.
    public static func continuing(_ current: BookSummary?, upNext: [UpNextBook], _ facts: CarFacts, limit: Int) -> [CarSection] {
        func needsConnection(_ id: String) -> Bool { facts.isOffline && !facts.here.contains(id) }
        let first = current.map {
            CarRow(id: $0.id, title: $0.title, detail: needsConnection($0.id) ? UpNextBook.needsConnection : facts.left($0.id, $0.duration))
        }
        let then = upNext.prefix(max(0, limit - (first == nil ? 0 : 1))).map { book in
            let detail = [book.author, facts.left(book.id, book.duration)].filter { !$0.isEmpty }.joined(separator: " · ")
            return CarRow(id: book.id, title: book.title, detail: needsConnection(book.id) ? UpNextBook.needsConnection : detail)
        }
        return [CarSection(header: nil, rows: first.map { [$0] } ?? []), CarSection(header: "Up Next", rows: then)].filter { !$0.rows.isEmpty }
    }

    /// The phone's list of new books, and with no connection those of them that play.
    public static func newest(_ books: [BookSummary], _ facts: CarFacts, limit: Int) -> [CarSection] {
        self.books(facts.isOffline ? books.filter { facts.here.contains($0.id) } : books, facts, limit: limit)
    }

    /// Books in the order they come in. What has no sound is not for the car.
    public static func books(_ books: [BookSummary], _ facts: CarFacts, limit: Int) -> [CarSection] {
        let rows = books.lazy.filter(\.isPlayable).prefix(limit).map(facts.row)
        return rows.isEmpty ? [] : [CarSection(header: nil, rows: Array(rows))]
    }

    /// The library by first letter of the title, cut at `limit` books in all, since the car
    /// shows a set number of rows.
    public static func library(_ books: [BookSummary], _ facts: CarFacts, limit: Int, sectionLimit: Int) -> [CarSection] {
        let sorted = books.filter(\.isPlayable).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.prefix(limit)
        var sections: [CarSection] = []
        var letter: String?
        var rows: [CarRow] = []
        for book in sorted {
            let first = initial(book.title)
            if first != letter, !rows.isEmpty {
                sections.append(CarSection(header: letter, rows: rows))
                rows = []
            }
            letter = first
            rows.append(facts.row(book))
        }
        if !rows.isEmpty { sections.append(CarSection(header: letter, rows: rows)) }
        guard sections.count > sectionLimit else { return sections }
        // Too many letters for the car: one list, no headers.
        return [CarSection(header: nil, rows: sections.flatMap(\.rows))]
    }

    /// The books on the phone, which play with no signal, by series and in the order of each as on the phone.
    public static func downloads(_ books: [DownloadedBook], _ facts: CarFacts, limit: Int) -> [CarSection] {
        self.books(DownloadGroup.groups(of: books).flatMap(\.books).map(\.summary), facts, limit: limit)
            .map { CarSection(header: "Downloads", rows: $0.rows) }
    }

    /// Whether only what stands under the names is new, such as the time left.
    public static func sameButForDetails(_ old: [CarSection], _ new: [CarSection]) -> Bool {
        func names(_ listing: [CarSection]) -> [[String?]] { listing.map { [$0.header] + $0.rows.flatMap { [$0.id, $0.title] } } }
        return names(old) == names(new)
    }

    /// The speeds the car's rate button steps through, wrapping at the end.
    public static func nextSpeed(after speed: Double) -> Double {
        let choices = [1.0, 1.25, 1.5, 1.75, 2.0]
        return choices.first { $0 > speed + 0.001 } ?? choices[0]
    }

    static func initial(_ title: String) -> String {
        guard let first = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .first(where: { $0.isLetter || $0.isNumber }) else { return "#" }
        return first.isLetter && first.isASCII ? String(first).uppercased() : "#"
    }
}
