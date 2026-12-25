import Foundation

/// A day by its date alone, as Audiobookshelf files listening ("2026-12-23"): Gregorian, by the
/// server's clock. It has no time zone, so it stays the same day wherever the listener is.
public struct CalendarDay: Hashable, Comparable, Sendable, Identifiable {
    public let month: CalendarMonth
    public let day: Int

    public var year: Int { month.year }
    public var id: String { key }
    public var key: String { String(format: "%04d-%02d-%02d", year, month.month, day) }

    init(month: CalendarMonth, day: Int) {
        self.month = month
        self.day = day
    }

    /// Nil for anything that isn't a date.
    public init?(key: String) {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let year = parts[0], let number = parts[1], let day = parts[2], (1...12).contains(number) else { return nil }
        let month = CalendarMonth(year: year, month: number)
        guard (1...month.length).contains(day) else { return nil }
        self.init(month: month, day: day)
    }

    /// The day it is at this moment in a time zone.
    public init(_ moment: Date, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: moment)
        self.init(month: CalendarMonth(year: parts.year!, month: parts.month!), day: parts.day!)
    }

    /// Noon UTC on this day, to show with `CalendarMonth.calendar`.
    public var date: Date {
        CalendarMonth.calendar.date(from: DateComponents(year: year, month: month.month, day: day, hour: 12))!
    }

    public func adding(_ days: Int) -> CalendarDay {
        CalendarDay(CalendarMonth.calendar.date(byAdding: .day, value: days, to: date)!, in: .gmt)
    }

    /// How many days from this one to that one.
    func days(to other: CalendarDay) -> Int { Int((other.date.timeIntervalSince(date) / 86_400).rounded()) }

    /// 1 for Sunday to 7 for Saturday, as `Calendar` counts.
    public var weekday: Int { CalendarMonth.calendar.component(.weekday, from: date) }

    public static func < (a: CalendarDay, b: CalendarDay) -> Bool { (a.month, a.day) < (b.month, b.day) }
}

public struct CalendarMonth: Hashable, Comparable, Sendable, Identifiable {
    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    /// Gregorian and UTC, whatever the phone is set to: the server's days are.
    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    public var id: Int { year * 12 + month }
    public var first: CalendarDay { CalendarDay(month: self, day: 1) }
    public var days: [CalendarDay] { (1...length).map { CalendarDay(month: self, day: $0) } }
    var length: Int { Self.calendar.range(of: .day, in: .month, for: first.date)!.count }

    public func adding(_ months: Int) -> CalendarMonth {
        let count = year * 12 + (month - 1) + months
        return CalendarMonth(year: count / 12, month: count % 12 + 1)
    }

    /// How many places a calendar leaves empty before the 1st.
    public func blanks(firstWeekday: Int) -> Int { (first.weekday - firstWeekday + 7) % 7 }

    public static func < (a: CalendarMonth, b: CalendarMonth) -> Bool { (a.year, a.month) < (b.year, b.month) }
}
