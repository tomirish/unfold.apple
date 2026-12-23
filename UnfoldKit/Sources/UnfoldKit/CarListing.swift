import Foundation

/// What the car shows: short lists a driver can take in at a glance. The CarPlay templates are
/// built from these, so the choices about what goes where are tested here, away from CarPlay.
public struct CarRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
}

public struct CarSection: Equatable, Sendable {
    public let header: String?
    public let rows: [CarRow]
}

public enum CarListing {
    /// Continue Listening: the books started, most recent first, with the time left.
    public static func continueListening(_ books: [BookSummary], progress: [String: MediaProgress],
                                         limit: Int) -> [CarSection] {
        let rows = books.prefix(limit).map {
            CarRow(id: $0.id, title: $0.title, detail: DurationText.left(duration: $0.duration, progress: progress[$0.id]))
        }
        return rows.isEmpty ? [] : [CarSection(header: nil, rows: rows)]
    }

    /// The library by first letter of the title, cut at `limit` books in all, since the car
    /// shows a set number of rows.
    public static func library(_ books: [BookSummary], limit: Int, sectionLimit: Int) -> [CarSection] {
        let sorted = books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.prefix(limit)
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
            rows.append(CarRow(id: book.id, title: book.title, detail: book.author))
        }
        if !rows.isEmpty { sections.append(CarSection(header: letter, rows: rows)) }
        guard sections.count > sectionLimit else { return sections }
        // Too many letters for the car: one list, no headers.
        return [CarSection(header: nil, rows: sections.flatMap(\.rows))]
    }

    /// The books on the phone, which play with no signal.
    public static func downloaded(_ books: [DownloadedBook], limit: Int) -> [CarSection] {
        let rows = books.prefix(limit).map { CarRow(id: $0.id, title: $0.title, detail: $0.author) }
        return rows.isEmpty ? [] : [CarSection(header: nil, rows: rows)]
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
