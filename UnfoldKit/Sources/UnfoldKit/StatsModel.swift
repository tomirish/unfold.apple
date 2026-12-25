import Foundation
import Observation

/// The Listening screen: loads the server's record and keeps the last good one when a refresh fails.
@MainActor
@Observable
public final class StatsModel {
    public private(set) var summary: ListeningSummary?
    public private(set) var error: ABSError?
    /// The books of the days, month by month as they are asked for. New with every load.
    public private(set) var dayBooks: DayBooks

    /// The range picked last on this device. A new listener starts with the week, for a year would be all but
    /// empty, and everybody else with the year.
    public var range: StatsRange { picked ?? (summary?.isNew == true ? .week : .year) }
    private var picked: StatsRange?
    static let rangeKey = "statsRange"

    private let api: any StatsAPI & SessionsAPI
    private let defaults: UserDefaults
    private let timeZone: TimeZone
    private let firstWeekday: Int
    private let now: @Sendable () -> Date
    private var loadedAt: Date?

    public init(api: any StatsAPI & SessionsAPI, timeZone: TimeZone = .current, firstWeekday: Int = Calendar.current.firstWeekday,
                defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        dayBooks = DayBooks(source: MonthBooks(api: api))
        self.timeZone = timeZone
        self.firstWeekday = firstWeekday
        self.defaults = defaults
        self.now = now
        picked = defaults.string(forKey: Self.rangeKey).flatMap(StatsRange.init)
    }

    public func pick(_ range: StatsRange) {
        picked = range
        defaults.set(range.rawValue, forKey: Self.rangeKey)
    }

    /// For the page coming on screen, from another tab: the server reads all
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
            dayBooks = DayBooks(source: MonthBooks(api: api))
            loadedAt = now()
            error = nil
        } catch is CancellationError {
            // The screen went away: nothing to say.
        } catch {
            self.error = error as? ABSError ?? .server(0)
        }
    }
}
