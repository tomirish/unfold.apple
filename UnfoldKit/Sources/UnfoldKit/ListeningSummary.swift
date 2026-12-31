import Foundation

/// Everything Listening Stats shows, worked out once from the server's answers. A nil piece is
/// one the server didn't send.
public struct ListeningSummary: Sendable, Equatable {
    /// Fewer listening days than this is a new listener, who starts with the week.
    static let daysForAYear = 7

    /// The day it is where the server is.
    public let today: CalendarDay
    public let total: Double?
    public let todaySeconds: Double?
    /// The first day with listening.
    public let since: CalendarDay?
    /// Days in a row up to today, or up to yesterday while today has nothing yet.
    public let streak: Int?
    public let isNew: Bool
    /// The five heard most, longest first. Podcasts are among them, marked.
    public let top: [ListenedItem]

    private let days: [CalendarDay: Double]?
    private let firstWeekday: Int

    public init(stats: ListeningStats, now: Date, timeZone: TimeZone, firstWeekday: Int) {
        let today = ListeningRecap.serverToday(stats, listenersToday: CalendarDay(now, in: timeZone))
        // A day to come is from a device whose clock is wrong.
        let days = stats.days?.filter { $0.key <= today }
        let heard = days ?? [:]
        self.today = today
        self.days = days
        self.firstWeekday = firstWeekday
        total = stats.totalTime
        todaySeconds = stats.today
        since = heard.keys.min()
        streak = days.map { Streak.runs($0.keys.sorted()).last.flatMap { $0.end >= today.adding(-1) ? $0.days : nil } ?? 0 }
        isNew = heard.count < Self.daysForAYear
        top = Array((stats.items ?? []).filter { $0.seconds > 0 }.prefix(5))
    }

    /// The server says this person has listened to nothing.
    public var isEmpty: Bool { days?.isEmpty == true && (total ?? 0) == 0 }
    /// The server answered with nothing this screen can show.
    public var isUnreadable: Bool { days == nil && total == nil && todaySeconds == nil && top.isEmpty }

    /// The days of one book, in as many bars at the most.
    public func total(of book: BookDays, most: Int) -> RangeTotal { RangeTotal(book: book, today: today, firstWeekday: firstWeekday, most: most) }

    /// This week, this month, this year, or that many of them back; or all there is. Nil when the server sent no days.
    public func total(of range: StatsRange, back: Int = 0) -> RangeTotal? {
        guard let days else { return nil }
        let (first, last) = bounds(of: range, back: back)
        // One bar alone says nothing: the first year of all time is shown by its months.
        let piece: RangeTotal.Piece = switch range {
        case .week, .month: .day
        case .year: .month
        case .all: first.year == last.year ? .month : .year
        }
        return RangeTotal(range: range, piece: piece, first: first, last: last, today: today, days: days)
    }

    private func bounds(of range: StatsRange, back: Int) -> (first: CalendarDay, last: CalendarDay) {
        switch range {
        case .week:
            let start = today.adding(-((today.weekday - firstWeekday + 7) % 7) - 7 * back)
            return (start, start.adding(6))
        case .month:
            let month = today.month.adding(-back)
            return (month.first, month.adding(1).first.adding(-1))
        case .year: return Self.years(today.year - back, today.year - back)
        case .all: return Self.years((since ?? today).year, today.year)
        }
    }

    private static func years(_ first: Int, _ last: Int) -> (CalendarDay, CalendarDay) {
        (CalendarMonth(year: first, month: 1).first, CalendarMonth(year: last + 1, month: 1).first.adding(-1))
    }

    /// How many back the range with this day is.
    public func back(to day: CalendarDay, in range: StatsRange) -> Int {
        guard range != .all else { return 0 }
        return (0...).first { bounds(of: range, back: $0).first <= day } ?? 0
    }

    /// Whether there was listening before the range so many back.
    public func hasEarlier(than back: Int, in range: StatsRange) -> Bool {
        guard range != .all, let since else { return false }
        return since < bounds(of: range, back: back).first
    }

    /// How many back the last one with listening is, before the present one.
    public func lastHeard(in range: StatsRange) -> Int? {
        guard range != .all, let day = days?.keys.filter({ $0 < bounds(of: range, back: 0).first }).max() else { return nil }
        return back(to: day, in: range)
    }

    /// A range beside the one before it. One that is not over yet counts the same days of both.
    public func comparison(of range: StatsRange, back: Int = 0) -> RangeComparison? {
        guard let days, hasEarlier(than: back, in: range) else { return nil }
        let (first, last) = bounds(of: range, back: back), before = bounds(of: range, back: back + 1)
        var until = before.last
        if today < last {
            until = switch range {
            case .week: before.first.adding(first.days(to: today))
            // The 31st beside a month of 30 days is beside all of it, and so is a leap day.
            case .month: CalendarDay(month: before.first.month, day: min(today.day, before.last.day))
            case .year, .all:
                { CalendarDay(month: $0, day: min(today.day, $0.length)) }(CalendarMonth(year: before.first.year, month: today.month.month))
            }
        }
        func sum(_ from: CalendarDay, _ to: CalendarDay) -> Double { days.reduce(0) { from <= $1.key && $1.key <= to ? $0 + $1.value : $0 } }
        return RangeComparison(more: sum(first, last) - sum(before.first, until), until: until == before.last ? nil : until)
    }
}
