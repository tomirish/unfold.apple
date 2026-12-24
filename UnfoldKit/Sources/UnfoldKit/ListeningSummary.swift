import Foundation

/// Everything the Listening screen shows, worked out once from the server's answers. A nil piece is
/// one the server didn't send.
public struct ListeningSummary: Sendable, Equatable {
    /// Fewer listening days than this is a new listener: seven bars, and no year yet.
    static let daysForAYear = 7

    /// The day it is where the server is.
    public let today: CalendarDay
    public let total: Double?
    public let todaySeconds: Double?
    public let week: Double?
    public let month: Double?
    /// The first day with listening.
    public let since: CalendarDay?
    /// Days in a row up to today, or up to yesterday while today has nothing yet.
    public let streak: Int?
    /// The longest run of days, once it beats the present one.
    public let best: Streak?
    public let isNew: Bool
    /// The last 30 days, or 7 for a new listener, oldest first.
    public let recentDays: [DayTotal]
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
    private let timeZone: TimeZone

    public init(stats: ListeningStats, finished: [CompletedBook]?, now: Date, timeZone: TimeZone, firstWeekday: Int) {
        let days = stats.days
        let heard = days ?? [:]
        let today = Self.serverToday(stats, listenersToday: CalendarDay(now, in: timeZone))
        self.today = today
        self.days = days
        self.timeZone = timeZone
        total = stats.totalTime
        todaySeconds = stats.today

        let weekStart = today.adding(-((today.weekday - firstWeekday + 7) % 7))
        week = days?.filter { weekStart <= $0.key && $0.key <= today }.reduce(0) { $0 + $1.value }
        month = days.map { MonthTotal(today.month, days: $0).seconds }
        since = heard.keys.min()

        let runs = Self.runs(heard.keys.sorted())
        let current = runs.last.flatMap { $0.end >= today.adding(-1) ? $0.days : nil } ?? 0
        streak = days.map { _ in current }
        best = runs.max { ($0.days, $0.end) < ($1.days, $1.end) }.flatMap { $0.days > current ? $0 : nil }

        isNew = heard.count < Self.daysForAYear
        let span = isNew ? 7 : 30
        recentDays = days == nil ? [] : (0..<span).reversed().map { back in
            let day = today.adding(-back)
            return DayTotal(day: day, seconds: heard[day] ?? 0)
        }

        // Until the new year has listening of its own, the last year with some stays.
        let shown = heard.keys.max().map { min($0.year, today.year) } ?? today.year
        year = YearTotal(year: shown, months: (1...12).map { MonthTotal(CalendarMonth(year: shown, month: $0), days: heard) })
        steps = TimeSteps(days: Array(heard.values))
        top = Array((stats.items ?? []).filter { $0.seconds > 0 }.prefix(5))
        titles = Dictionary((stats.items ?? []).map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        self.finished = finished?.filter { CalendarDay($0.at, in: timeZone).year == shown }.sorted { $0.at > $1.at }
        recentSessions = stats.recentSessions
    }

    /// Whether there are days enough for the year to say something.
    public var showsYear: Bool { days != nil && !isNew }
    /// The server says this person has listened to nothing.
    public var isEmpty: Bool { days?.isEmpty == true && (total ?? 0) == 0 }
    /// The server answered with nothing this screen can show.
    public var isUnreadable: Bool { days == nil && total == nil && todaySeconds == nil && top.isEmpty }

    /// The day with the most listening among `recentDays`.
    public var busiest: DayTotal? {
        recentDays.max { $0.seconds < $1.seconds }.flatMap { $0.seconds > 0 ? $0 : nil }
    }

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

    /// Every run of days one after another, oldest first.
    private static func runs(_ days: [CalendarDay]) -> [Streak] {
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

public struct Streak: Equatable, Sendable {
    public let days: Int
    public let end: CalendarDay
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
