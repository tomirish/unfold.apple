import Foundation
import Observation

/// How a screen of books is laid out.
public enum BookLayout: String, CaseIterable, Sendable {
    case list, grid
}

/// List or covers, which each screen remembers for itself.
@MainActor
@Observable
public final class BookLayouts {
    public enum Screen: String, CaseIterable, Sendable {
        case books, series, authors, narrators, ebooks, lists, new, upNext, downloads, bookmarks

        /// Covers where a picture stands for many books, a list where there is something to read. A Mac's window has room
        /// for the covers of every book.
        func usual(onMac: Bool) -> BookLayout {
            switch self {
            case .series, .authors, .narrators: .grid
            case .books: onMac ? .grid : .list
            case .ebooks, .lists, .new, .upNext, .downloads, .bookmarks: .list
            }
        }
    }

    #if os(macOS)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif
    private var chosen: [Screen: BookLayout]
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        chosen = Dictionary(uniqueKeysWithValues: Screen.allCases.compactMap { screen in
            defaults.string(forKey: Self.key(screen)).flatMap(BookLayout.init).map { (screen, $0) }
        })
    }

    public subscript(screen: Screen) -> BookLayout {
        get { chosen[screen] ?? screen.usual(onMac: Self.isMac) }
        set {
            chosen[screen] = newValue
            defaults.set(newValue.rawValue, forKey: Self.key(screen))
        }
    }

    private static func key(_ screen: Screen) -> String { "layout.\(screen.rawValue)" }
}

/// A series a book is in and its number there, as the server writes it.
public struct SeriesPlace: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let number: String?
}

/// Downloaded books that belong together on the Downloads screen.
public struct DownloadGroup: Sendable, Equatable, Identifiable {
    /// Nil for the books outside any series, which come last.
    public let series: SeriesPlace?
    public let books: [DownloadedBook]
    public var id: String { series?.id ?? "" }

    /// The downloads by series, in the order of each. It needs no server.
    public static func groups(of books: [DownloadedBook]) -> [DownloadGroup] {
        let counts = books.flatMap { $0.series ?? [] }.reduce(into: [String: Int]()) { $0[$1.id, default: 0] += 1 }
        // Of several series, the one with the most books here.
        func home(_ book: DownloadedBook) -> SeriesPlace? {
            var best: SeriesPlace?
            for next in book.series ?? [] where counts[next.id] ?? 0 > best.flatMap({ counts[$0.id] }) ?? 0 { best = next }
            return best
        }
        let homes = books.map { (book: $0, home: home($0)) }
        return Dictionary(grouping: homes) { $0.home?.id }.map { _, members in
            let ordered = members.sorted { a, b in
                let x = a.home?.number.flatMap(SeriesNumber.init), y = b.home?.number.flatMap(SeriesNumber.init)
                if let x, let y, x != y { return (x.first, x.last) < (y.first, y.last) }
                if (x == nil) != (y == nil) { return x != nil }
                return a.book.title.localizedStandardCompare(b.book.title) == .orderedAscending
            }
            return DownloadGroup(series: members[0].home, books: ordered.map(\.book))
        }.sorted { a, b in
            guard let x = a.series, let y = b.series else { return a.series != nil }
            return x.name.localizedStandardCompare(y.name) == .orderedAscending
        }
    }
}
