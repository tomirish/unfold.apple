import Foundation

/// The signed-in person's listening, as /api/me/listening-stats sends it. Times are seconds.
public struct ListeningStats: Decodable, Sendable, Equatable {
    public struct Item: Decodable, Sendable, Equatable {
        public struct Metadata: Decodable, Sendable, Equatable {
            public struct Author: Decodable, Sendable, Equatable { public let name: String }
            public let title: String?
            public let authors: [Author]?
        }

        public let id: String
        public let mediaMetadata: Metadata?
        public let timeListening: Double
    }

    public struct Recent: Decodable, Sendable, Equatable, Identifiable {
        public let id: String
        public let libraryItemId: String?
        public let displayTitle: String?
        public let displayAuthor: String?
        public let timeListening: Double
        public let updatedAt: Double
        public let date: String?
    }

    public let totalTime: Double
    public let today: Double
    public let days: [String: Double]
    public let items: [String: Item]
    public let recentSessions: [Recent]

    enum CodingKeys: String, CodingKey { case totalTime, today, days, items, recentSessions }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        totalTime = try c.decodeIfPresent(Double.self, forKey: .totalTime) ?? 0
        today = try c.decodeIfPresent(Double.self, forKey: .today) ?? 0
        days = try c.decodeIfPresent([String: Double].self, forKey: .days) ?? [:]
        items = try c.decodeIfPresent([String: Item].self, forKey: .items) ?? [:]
        recentSessions = try c.decodeIfPresent([Recent].self, forKey: .recentSessions) ?? []
    }

    /// One bar per day for the last `count` days, oldest first, ending today. The server names
    /// days by the Gregorian date where it runs; that is the phone's date for nearly everyone.
    public func lastDays(_ count: Int, endingOn today: Date, calendar: Calendar = .current) -> [DayTotal] {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return (0..<count).reversed().compactMap { back in
            guard let day = gregorian.date(byAdding: .day, value: -back, to: today) else { return nil }
            let parts = gregorian.dateComponents([.year, .month, .day], from: day)
            let key = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            return DayTotal(day: key, seconds: days[key] ?? 0)
        }
    }

    /// The books listened to most, longest first.
    public func topBooks(_ count: Int) -> [BookTotal] {
        items.values
            .sorted { ($0.timeListening, $1.id) > ($1.timeListening, $0.id) }
            .prefix(count)
            .map { BookTotal(id: $0.id, title: $0.mediaMetadata?.title ?? "Untitled",
                             author: $0.mediaMetadata?.authors?.map(\.name).joined(separator: ", ") ?? "",
                             seconds: $0.timeListening) }
    }

    /// Days in a row with some listening, counting back from today (or from yesterday, so a
    /// streak isn't lost before today's listening).
    public func streak(endingOn today: Date, calendar: Calendar = .current) -> Int {
        let window = lastDays(366, endingOn: today, calendar: calendar).reversed().map(\.seconds)
        let start = window.first == 0 ? 1 : 0
        return window.dropFirst(start).prefix { $0 > 0 }.count
    }
}

public struct DayTotal: Equatable, Sendable, Identifiable {
    public let day: String
    public let seconds: Double
    public var id: String { day }
}

public struct BookTotal: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let author: String
    public let seconds: Double
}

public protocol StatsAPI: Sendable {
    func listeningStats() async throws -> ListeningStats
}

extension ABSClient: StatsAPI {
    public func listeningStats() async throws -> ListeningStats {
        try decode(ListeningStats.self, try await get("api/me/listening-stats"))
    }
}
