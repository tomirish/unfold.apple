import Foundation

/// The hours in which the sleep timer starts by itself, in minutes from midnight. They go by the clock
/// on the phone at that moment, over midnight, a change of time zone and of daylight saving.
public struct NightHours: Equatable, Sendable {
    public var from: Int
    public var until: Int

    public init(from: Int, until: Int) {
        self.from = from
        self.until = until
    }

    /// The same time twice is all the way round.
    func contains(_ minute: Int) -> Bool {
        from < until ? minute >= from && minute < until : minute >= from || minute < until
    }

    /// Whether the timer starts now. Turned off by hand, it waits until the clock next shows From.
    func startTimer(at now: Date, in timeZone: TimeZone, timer: SleepTimer, isInCar: Bool, turnedOffAt: Date?) -> Bool {
        guard timer == .off, !isInCar, let tonight = night(at: now, in: timeZone) else { return false }
        return turnedOffAt.map { began(before: $0, in: timeZone) != tonight } ?? true
    }

    /// The night it is, by the day it began on. Nil outside the hours.
    func night(at now: Date, in timeZone: TimeZone) -> CalendarDay? {
        contains(Self.minute(of: now, in: timeZone)) ? began(before: now, in: timeZone) : nil
    }

    /// The day on which the clock last showed From.
    private func began(before moment: Date, in timeZone: TimeZone) -> CalendarDay {
        let day = CalendarDay(moment, in: timeZone)
        return Self.minute(of: moment, in: timeZone) >= from ? day : day.adding(-1)
    }

    private static func minute(of moment: Date, in timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: moment)
        return parts.hour! * 60 + parts.minute!
    }
}

/// The sleep timer that runs started by itself. Gone once it ends, or the listener sets one.
public struct NightStart: Equatable, Sendable {
    public let at: Date
    /// How long it is, 0 for the end of the chapter, and From, in minutes from midnight.
    public let minutes: Int, from: Int
    let night: CalendarDay
}
