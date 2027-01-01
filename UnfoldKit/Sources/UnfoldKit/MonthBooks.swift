import Foundation

/// One listening session, cut down to what the month needs.
public struct ListenedSession: Decodable, Sendable, Equatable {
    public let id: String
    /// The day the server files it under: the day it began.
    public let day: CalendarDay?
    public let itemID: String?
    /// The book's title, or the podcast's rather than the episode's.
    public let title: String
    public let isPodcast: Bool
    public let seconds: Double
    public let libraryID: String?
    /// When the play began, by the clock of the server or of the phone that was offline.
    public let startedAt: Date?
    /// When it was last heard. The server sends sessions in this order, newest first.
    public let updatedAt: Date?

    init(id: String, day: CalendarDay?, itemID: String?, title: String, isPodcast: Bool, seconds: Double, libraryID: String? = nil, startedAt: Date? = nil, updatedAt: Date?) {
        self.id = id
        self.day = day
        self.itemID = itemID
        self.title = title
        self.isPodcast = isPodcast
        self.seconds = seconds
        self.libraryID = libraryID
        self.startedAt = startedAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey { case id, date, libraryItemId, libraryId, mediaType, displayTitle, mediaMetadata, timeListening, startedAt, updatedAt }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let details = try? c.decode(MediaDetails.self, forKey: .mediaMetadata)
        let shown = try? c.decode(BookTitle.self, forKey: .displayTitle)
        id = try c.decode(String.self, forKey: .id)
        day = (try? c.decode(String.self, forKey: .date)).flatMap(CalendarDay.init(key:))
        itemID = try? c.decode(String.self, forKey: .libraryItemId)
        isPodcast = (try? c.decode(String.self, forKey: .mediaType)) == "podcast"
        title = (isPodcast ? details?.title ?? shown : shown ?? details?.title)?.wrappedValue ?? "Untitled"
        seconds = (try? c.decode(Double.self, forKey: .timeListening)) ?? 0
        libraryID = try? c.decode(String.self, forKey: .libraryId)
        startedAt = (try? c.decode(Double.self, forKey: .startedAt)).map { Date(timeIntervalSince1970: $0 / 1000) }
        updatedAt = (try? c.decode(Double.self, forKey: .updatedAt)).map { Date(timeIntervalSince1970: $0 / 1000) }
    }
}

public struct SessionPage: Sendable {
    public let sessions: [ListenedSession]
    /// How many pages there are, when the server says.
    public let pages: Int?
}

public protocol SessionsAPI: Sendable {
    /// Pages count from 0, newest listening first.
    func listeningSessions(page: Int, size: Int) async throws -> SessionPage
    /// Those of one book alone. The server refuses for one that it doesn't have any more.
    func listeningSessions(of item: String, page: Int, size: Int) async throws -> SessionPage
}

extension ABSClient: SessionsAPI {
    public func listeningSessions(page: Int, size: Int) async throws -> SessionPage { try await sessions("api/me/listening-sessions", page, size) }

    public func listeningSessions(of item: String, page: Int, size: Int) async throws -> SessionPage {
        try await sessions("api/me/item/listening-sessions/\(item)", page, size)
    }

    private func sessions(_ path: String, _ page: Int, _ size: Int) async throws -> SessionPage {
        struct Response: Decodable {
            let sessions: [Lenient<ListenedSession>]
            let numPages: Int?
        }
        let data = try await get(path, query: [URLQueryItem(name: "itemsPerPage", value: String(size)),
                                               URLQueryItem(name: "page", value: String(page))])
        let response = try decode(Response.self, data)
        return SessionPage(sessions: response.sessions.compactMap(\.value), pages: response.numPages)
    }
}

/// A book or podcast heard on a day, and for how long.
public struct DayBook: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let isPodcast: Bool
    public internal(set) var seconds: Double
    /// The library it was in.
    public var libraryID: String?
    /// When it was heard, the first one first.
    public internal(set) var sittings: [Sitting] = []
}

/// The days one book was heard.
public struct BookDays: Equatable, Sendable {
    public let days: [CalendarDay: Double]
    /// Whether these are all of them, and not only the last.
    public let isWhole: Bool

    public init(days: [CalendarDay: Double], isWhole: Bool) {
        self.days = days
        self.isWhole = isWhole
    }
}

/// Finds what was heard on each day of a month. The server only gives sessions in pages from
/// the newest back, and each page is heavy, so this asks for the pages that can hold the month and
/// keeps the last few for the months next to it.
public actor MonthBooks {
    private static let mostKept = 24

    /// So many pages are read for one book at the most: the heavy ones for all books, and those of the book alone.
    static let mostRead = 20

    private let api: any SessionsAPI
    private let size: Int
    private var kept: [Int: SessionPage] = [:]

    public init(api: any SessionsAPI, size: Int = 50) {
        self.api = api
        self.size = size
    }

    /// Each day's, the one heard longest first.
    public func books(of month: CalendarMonth) async throws -> [CalendarDay: [DayBook]] {
        let last = (try await page(0).pages).map { max(0, $0 - 1) }
        var number = try await firstPage(for: month, last: last ?? 0)
        var seen: Set<String> = []
        var heard: [CalendarDay: [String: DayBook]] = [:], plays: [CalendarDay: [String: [ListenedSession]]] = [:]
        while true {
            let sessions = try await page(number).sessions
            // Listening done meanwhile pushes sessions on to the next page, where they come again.
            let new = sessions.filter { seen.insert($0.id).inserted }
            for session in new {
                guard let day = session.day, day.month == month, let item = session.itemID, session.seconds > 0 else { continue }
                let book = DayBook(id: item, title: session.title, isPodcast: session.isPodcast, seconds: 0, libraryID: session.libraryID)
                heard[day, default: [:]][item, default: book].seconds += session.seconds
                plays[day, default: [:]][item, default: []].append(session)
            }
            guard !new.isEmpty, !sessions.last!.isBefore(month), number < last ?? .max else { break }
            number += 1
        }
        for (day, books) in plays { for (item, sessions) in books { heard[day]?[item]?.sittings = Sitting.all(of: sessions) } }
        return heard.mapValues { $0.values.sorted { ($0.seconds, $1.id) > ($1.seconds, $0.id) } }
    }

    /// All the days of a book, however long ago. `heard` is all its time, where the server told it: with that found there is
    /// nothing more to look for.
    public func days(of item: String, heard: Double?) async throws -> BookDays {
        do {
            return try await days(of: item, heard: nil) { try await self.api.listeningSessions(of: item, page: $0, size: self.size) }
        } catch ABSError.server(404) {
            // It is gone from the server, and its sessions are still among all the others. Those of the month it was tapped
            // in have been read, and may be further back than is looked here.
            return try await days(of: item, heard: heard, known: { self.kept.values.flatMap(\.sessions) }) { try await self.page($0) }
        }
    }

    private func days(of item: String, heard: Double?, known: () -> [ListenedSession] = { [] }, pages: (Int) async throws -> SessionPage) async throws -> BookDays {
        var seen: Set<String> = [], counted: Set<String> = [], days: [CalendarDay: Double] = [:], found = 0.0
        func count(_ sessions: [ListenedSession]) {
            for session in sessions where session.itemID == item && session.seconds > 0 {
                guard let day = session.day, counted.insert(session.id).inserted else { continue }
                days[day, default: 0] += session.seconds
                found += session.seconds
            }
        }
        func isAllFound() -> Bool { heard.map { found >= $0 - 1 } ?? false }
        for number in 0..<Self.mostRead {
            try Task.checkCancellation()
            // Each time: after a refresh the month is on its way too, and may not be kept until the end.
            count(known())
            if !days.isEmpty, isAllFound() { return BookDays(days: days, isWhole: true) }
            let page = try await pages(number)
            let new = page.sessions.filter { seen.insert($0.id).inserted }
            count(new)
            if new.isEmpty || number + 1 >= page.pages ?? .max || isAllFound() { return BookDays(days: days, isWhole: true) }
        }
        return BookDays(days: days, isWhole: false)
    }

    /// The first page that isn't all newer than the month: in longer and longer steps from the
    /// newest, so this month costs one page, then by halves.
    private func firstPage(for month: CalendarMonth, last: Int) async throws -> Int {
        var low = 0, high = 0, step = 1
        while high < last, try await page(high).sessions.last?.isAfter(month) == true {
            low = high + 1
            high = min(last, high + step)
            step *= 2
        }
        while low < high {
            let middle = (low + high) / 2
            if try await page(middle).sessions.last?.isAfter(month) == true { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func page(_ number: Int) async throws -> SessionPage {
        if let page = kept[number] { return page }
        try Task.checkCancellation()
        let page = try await api.listeningSessions(page: number, size: size)
        if kept.count >= Self.mostKept, let far = kept.keys.filter({ $0 != 0 }).max(by: { abs($0 - number) < abs($1 - number) }) {
            kept[far] = nil
        }
        kept[number] = page
        return page
    }
}

private extension ListenedSession {
    /// Whether this and everything heard before it falls short of the month, in any time zone: a
    /// session is never filed under a later day than it was last heard.
    func isBefore(_ month: CalendarMonth) -> Bool {
        let start = month.first.date.addingTimeInterval(-12 * 3600)
        return updatedAt.map { $0 < start.addingTimeInterval(-14 * 3600) } ?? day.map { $0 < month.first } ?? false
    }

    /// Whether this and everything heard after it is past the month, in any time zone. Three days
    /// are allowed for a session left open: it keeps the day it began on.
    func isAfter(_ month: CalendarMonth) -> Bool {
        let end = month.adding(1).first.date.addingTimeInterval(-12 * 3600)
        return updatedAt.map { $0 > end.addingTimeInterval((12 + 72) * 3600) } ?? false
    }
}
