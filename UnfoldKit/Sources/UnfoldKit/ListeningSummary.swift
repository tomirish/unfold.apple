import Foundation

/// Everything the Listening screen shows, worked out once from the server's answers. A nil piece is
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
    /// The last year with listening.
    public let year: YearTotal
    public let steps: TimeSteps
    /// The five heard most, longest first. Podcasts are among them, marked.
    public let top: [ListenedItem]
    /// The books finished in `year`, newest first.
    public let finished: [CompletedBook]?
    public let recentSessions: [ListeningStats.Recent]
    /// Titles by item, for the covers of finished books.
    public let titles: [String: String]

    private let days: [CalendarDay: Double]?
    private let everFinished: [CompletedBook]?
    private let timeZone: TimeZone
    private let firstWeekday: Int

    public init(stats: ListeningStats, finished: [CompletedBook]?, now: Date, timeZone: TimeZone, firstWeekday: Int) {
        let today = Self.serverToday(stats, listenersToday: CalendarDay(now, in: timeZone))
        // A day to come is from a device whose clock is wrong.
        let days = stats.days?.filter { $0.key <= today }
        let heard = days ?? [:]
        self.today = today
        self.days = days
        everFinished = finished
        self.timeZone = timeZone
        self.firstWeekday = firstWeekday
        total = stats.totalTime
        todaySeconds = stats.today
        since = heard.keys.min()
        streak = days.map { Streak.runs($0.keys.sorted()).last.flatMap { $0.end >= today.adding(-1) ? $0.days : nil } ?? 0 }
        isNew = heard.count < Self.daysForAYear

        // Until the new year has listening of its own, the last year with some stays.
        let shown = heard.keys.max()?.year ?? today.year
        year = YearTotal(shown, days: heard)
        steps = TimeSteps(days: Array(heard.values))
        top = Array((stats.items ?? []).filter { $0.seconds > 0 }.prefix(5))
        titles = Dictionary((stats.items ?? []).map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        self.finished = finished?.filter { CalendarDay($0.at, in: timeZone).year == shown }.sorted { $0.at > $1.at }
        recentSessions = stats.recentSessions
    }

    /// The server says this person has listened to nothing.
    public var isEmpty: Bool { days?.isEmpty == true && (total ?? 0) == 0 }
    /// The server answered with nothing this screen can show.
    public var isUnreadable: Bool { days == nil && total == nil && todaySeconds == nil && top.isEmpty }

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
        return RangeTotal(range: range, piece: piece, first: first, last: last, today: today, days: days, finished: everFinished, isFinished: day(of:))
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

    /// Every month of a year.
    public func total(ofYear year: Int) -> YearTotal { YearTotal(year, days: days ?? [:]) }

    public func total(of month: CalendarMonth) -> MonthTotal { MonthTotal(month, days: days ?? [:]) }

    /// The listener's day when they finished a book. The server sends the moment, not a day.
    public func day(of book: CompletedBook) -> CalendarDay { CalendarDay(book.at, in: timeZone) }

    /// The server names days by its own clock and doesn't say which day it is on. Its date is the
    /// listener's, or a day either side when they are in other time zones; the day whose listening
    /// adds up to the server's figure for today tells which.
    private static func serverToday(_ stats: ListeningStats, listenersToday: CalendarDay) -> CalendarDay {
        guard let days = stats.days else { return listenersToday }
        let next = listenersToday.adding(1)
        guard let today = stats.today else { return days[next] == nil ? listenersToday : next }
        return [listenersToday, next, listenersToday.adding(-1)].first { abs((days[$0] ?? 0) - today) < 0.5 } ?? listenersToday
    }
}

public struct Streak: Equatable, Sendable {
    public let days: Int
    public let end: CalendarDay

    /// Every run of days one after another, oldest first.
    static func runs(_ days: [CalendarDay]) -> [Streak] {
        var runs: [Streak] = []
        for day in days {
            if let last = runs.last, last.end.adding(1) == day {
                runs[runs.count - 1] = Streak(days: last.days + 1, end: day)
            } else {
                runs.append(Streak(days: 1, end: day))
            }
        }
        return runs
    }
}

public struct DayTotal: Equatable, Sendable, Identifiable {
    public let day: CalendarDay
    public let seconds: Double
    public var id: CalendarDay { day }
}

/// One month's listening, a total for every day of it.
public struct MonthTotal: Equatable, Sendable, Identifiable {
    public let month: CalendarMonth
    public let days: [DayTotal]
    public var id: CalendarMonth { month }
    public var seconds: Double { days.reduce(0) { $0 + $1.seconds } }
    public var daysHeard: Int { days.count { $0.seconds > 0 } }

    init(_ month: CalendarMonth, days heard: [CalendarDay: Double]) {
        self.month = month
        days = month.days.map { DayTotal(day: $0, seconds: heard[$0] ?? 0) }
    }
}

public struct YearTotal: Equatable, Sendable {
    public let year: Int
    /// January to December.
    public let months: [MonthTotal]
    public var seconds: Double { months.reduce(0) { $0 + $1.seconds } }
    public var daysHeard: Int { months.reduce(0) { $0 + $1.daysHeard } }

    init(_ year: Int, days: [CalendarDay: Double]) {
        self.year = year
        months = (1...12).map { MonthTotal(CalendarMonth(year: year, month: $0), days: days) }
    }
}

/// The steps of colour in the year: the listener's own days cut into quarters, at times a person
/// would name.
public struct TimeSteps: Equatable, Sendable {
    /// Where the second step and each one after it starts, in seconds.
    let starts: [Double]

    private static let plainMinutes = [1, 2, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, 300, 360, 480, 600, 720]

    init(starts: [Double]) { self.starts = starts }

    init(days: [Double]) {
        let sorted = days.sorted()
        let quarters = sorted.isEmpty ? [] : [1, 2, 3].map { sorted[sorted.count * $0 / 4] / 60 }
        let plain = quarters.map { minutes in
            Self.plainMinutes.min { abs(Double($0) - minutes) < abs(Double($1) - minutes) }!
        }
        self.init(starts: Set(plain).sorted().map { Double($0) * 60 })
    }

    /// How many steps there are, the lightest being 1.
    public var count: Int { starts.isEmpty ? 0 : starts.count + 1 }

    /// The step a day falls in, 0 for a day with no listening. Counted in the whole minutes the
    /// screen shows, so a day that reads "30 min" is coloured as 30 min.
    public func level(_ seconds: Double) -> Int {
        guard seconds > 0 else { return 0 }
        let shown = (seconds / 60).rounded() * 60
        return 1 + starts.count { $0 <= shown }
    }

    /// The key's words, lightest step first: "under 30 min", "30 min", "1 h", "2 h or more".
    public var key: [String] {
        guard let first = starts.first else { return [] }
        let names = starts.map(DurationText.plain)
        return ["under \(DurationText.plain(first))"] + names.dropLast() + ["\(names.last!) or more"]
    }
}
