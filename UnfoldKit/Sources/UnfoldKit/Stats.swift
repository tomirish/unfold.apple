import Foundation

/// The signed-in person's listening, as /api/me/listening-stats sends it. Times are seconds. What
/// the server leaves out is nil, so a screen can leave it out too instead of showing a zero.
public struct ListeningStats: Decodable, Sendable, Equatable {
    /// A session, for when its book was heard last.
    struct Recent: Decodable, Sendable, Equatable {
        let itemID: String?
        var updatedAt: Date? { updated.map { Date(timeIntervalSince1970: $0 / 1000) } }
        private let updated: Double?

        enum CodingKeys: String, CodingKey { case itemID = "libraryItemId", updated = "updatedAt" }
    }

    public let totalTime: Double?
    /// Since midnight by the server's clock.
    public let today: Double?
    /// The days with some listening.
    public let days: [CalendarDay: Double]?
    /// Longest first.
    public let items: [ListenedItem]?
    /// The last ten, newest first.
    let recentSessions: [Recent]

    enum CodingKeys: String, CodingKey { case totalTime, today, days, items, recentSessions }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        totalTime = try? c.decode(Double.self, forKey: .totalTime)
        today = try? c.decode(Double.self, forKey: .today)
        days = (try? c.decode([String: Lenient<Double>].self, forKey: .days)).map { rows in
            Dictionary(uniqueKeysWithValues: rows.compactMap { key, row in
                guard let day = CalendarDay(key: key), let seconds = row.value, seconds > 0 else { return nil }
                return (day, seconds)
            })
        }
        items = (try? c.decode([String: Lenient<RawItem>].self, forKey: .items)).map { rows in
            rows.values.compactMap { $0.value?.item }.sorted { ($0.seconds, $1.id) > ($1.seconds, $0.id) }
        }
        recentSessions = ((try? c.decode([Lenient<Recent>].self, forKey: .recentSessions)) ?? []).compactMap(\.value)
    }

    private struct RawItem: Decodable {
        let id: String
        let mediaMetadata: MediaDetails?
        let timeListening: Double

        var item: ListenedItem {
            ListenedItem(id: id, title: mediaMetadata?.title?.wrappedValue ?? "Untitled", author: mediaMetadata?.byline ?? "",
                         isPodcast: mediaMetadata?.isPodcast ?? false, seconds: timeListening)
        }
    }
}

/// What the server says about a book or podcast heard. Only a podcast has one `author`
/// and a feed; a book has a list of `authors`.
struct MediaDetails: Decodable {
    struct Author: Decodable { let name: String? }
    let title: BookTitle?
    let author: String?
    let authors: [Author]?
    let feedUrl: String?

    var byline: String? { authors?.compactMap(\.name).joined(separator: ", ") ?? author }
    var isPodcast: Bool { authors == nil && (author != nil || feedUrl != nil) }
}

/// A book or podcast and how long it was listened to.
public struct ListenedItem: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let author: String
    public let isPodcast: Bool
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
