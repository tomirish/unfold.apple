import Foundation
import Observation

/// The Listening screen: loads the server's record and keeps the last good one when a refresh fails.
@MainActor
@Observable
public final class StatsModel {
    public private(set) var summary: ListeningSummary?
    public private(set) var error: ABSError?
    /// Shared by the months opened from here, so each page is asked for once. New with every load.
    public private(set) var covers: MonthCovers

    private let api: any StatsAPI & SessionsAPI
    private let timeZone: TimeZone
    private let firstWeekday: Int
    private let now: @Sendable () -> Date
    private var loadedAt: Date?

    public init(api: any StatsAPI & SessionsAPI, timeZone: TimeZone = .current, firstWeekday: Int = Calendar.current.firstWeekday,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        covers = MonthCovers(api: api)
        self.timeZone = timeZone
        self.firstWeekday = firstWeekday
        self.now = now
    }

    /// For the page coming on screen, from another tab or from a month it opened: the server reads all
    /// the listening there is for each answer, so a recent one is kept.
    public func open() async {
        if let loadedAt, now().timeIntervalSince(loadedAt) < Self.oldAfter { return }
        await load()
    }
    private static let oldAfter: TimeInterval = 600

    public func load() async {
        do {
            let api = self.api
            async let books = try? api.finishedBooks()
            let stats = try await api.listeningStats()
            summary = ListeningSummary(stats: stats, finished: await books ?? nil, now: now(), timeZone: timeZone, firstWeekday: firstWeekday)
            covers = MonthCovers(api: api)
            loadedAt = now()
            error = nil
        } catch is CancellationError {
            // The screen went away: nothing to say.
        } catch {
            self.error = error as? ABSError ?? .server(0)
        }
    }
}
