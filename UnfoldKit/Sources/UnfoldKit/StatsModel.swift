import Foundation
import Observation

/// The Listening screen: loads the server's record and keeps the last good one when a refresh fails.
@MainActor
@Observable
public final class StatsModel {
    public private(set) var summary: ListeningSummary?
    public private(set) var error: ABSError?

    private let api: any StatsAPI
    private let timeZone: TimeZone
    private let firstWeekday: Int
    private let now: @Sendable () -> Date

    public init(api: any StatsAPI, timeZone: TimeZone = .current, firstWeekday: Int = Calendar.current.firstWeekday,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        self.timeZone = timeZone
        self.firstWeekday = firstWeekday
        self.now = now
    }

    public func load() async {
        do {
            let api = self.api
            async let books = try? api.finishedBooks()
            let stats = try await api.listeningStats()
            summary = ListeningSummary(stats: stats, finished: await books ?? nil, now: now(), timeZone: timeZone, firstWeekday: firstWeekday)
            error = nil
        } catch is CancellationError {
            // The screen went away: nothing to say.
        } catch {
            self.error = error as? ABSError ?? .server(0)
        }
    }
}
