import Foundation

/// Listening from one time to another, short pauses and all.
public struct Sitting: Equatable, Sendable {
    public let start: Date
    /// Nil when only the start is sure.
    public internal(set) var end: Date?

    /// A pause this long or longer makes two of them.
    static let pause: TimeInterval = 15 * 60

    /// The server keeps when a session began, when it was last heard and for how long, but no pauses, and a
    /// session can stay open through long ones. So its end is told only when nearly all in between was
    /// listening. An end before that much could have been heard is none either: an app that sends its
    /// listening later may set that time by the book's place.
    static func all(of sessions: [ListenedSession]) -> [Sitting] {
        var sittings: [Sitting] = []
        let plays = sessions.compactMap { session in session.startedAt.map { (start: $0, session: session) } }.sorted { $0.start < $1.start }
        for (start, session) in plays {
            let length = session.updatedAt.map { $0.timeIntervalSince(start) } ?? 0
            let isWhole = length >= session.seconds - 60 && length - session.seconds < pause
            let end = isWhole ? session.updatedAt : nil
            if let end, let last = sittings.lastIndex(where: { $0.end != nil }), let before = sittings[last].end, start.timeIntervalSince(before) < pause {
                sittings[last].end = max(before, end)
            } else {
                sittings.append(Sitting(start: start, end: end))
            }
        }
        return sittings
    }

    /// "7:10 AM to 8:05 AM", or "Started 7:10 AM". The server files a session under the day it began by the
    /// server's clock. Where that is another day here, the weekday stands before the time.
    public func text(on day: CalendarDay, timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        var time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        time.timeZone = timeZone
        var from = start.formatted(time)
        if CalendarDay(start, in: timeZone) != day {
            var weekday = Date.FormatStyle(locale: locale).weekday(.abbreviated)
            weekday.timeZone = timeZone
            from = "\(start.formatted(weekday)) \(from)"
        }
        guard let end else { return "Started \(from)" }
        let to = end.formatted(time)
        return start.formatted(time) == to ? from : "\(from) to \(to)"
    }
}
