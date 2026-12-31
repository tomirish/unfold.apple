import Foundation

/// The stretch of time Listening Stats shows.
public enum StatsRange: String, CaseIterable, Sendable {
    case week, month, year, all
}

/// How much more or less than in the range before.
public struct RangeComparison: Equatable, Sendable {
    /// In seconds; below 0 it was less.
    public let more: Double
    /// The day the range before is counted up to. Nil when all of it is.
    public let until: CalendarDay?
}

/// Listening from one day to another, a bar for each piece of it. Every range is added up from the same
/// days, so a month is its days and a year its months.
public struct RangeTotal: Equatable, Sendable {
    /// What a bar stands for.
    public enum Piece: Sendable { case day, week, month, year }

    public struct Bar: Equatable, Sendable, Identifiable {
        /// The day it stands for, or the first of its week, month or year.
        public let first: CalendarDay
        public let seconds: Double
        public let daysHeard: Int
        /// Whether today is in it.
        public let isNow: Bool
        /// Whether all of it is still to come.
        public let isAhead: Bool
        public var id: CalendarDay { first }
    }

    /// Nil for the days of one book.
    public let range: StatsRange?
    public let piece: Piece
    /// The whole of it, days to come too.
    public let first: CalendarDay
    public let last: CalendarDay
    /// Oldest first.
    public let bars: [Bar]
    /// Listening a day, from the first day there was any up to today.
    public let average: Double
    /// The longest run of days in it, the last one when two are as long.
    public let best: Streak?

    public var seconds: Double { bars.reduce(0) { $0 + $1.seconds } }
    public var daysHeard: Int { bars.reduce(0) { $0 + $1.daysHeard } }
    public var busiest: Bar? { bars.max { $0.seconds < $1.seconds }.flatMap { $0.seconds > 0 ? $0 : nil } }
    /// Each bar's share of the highest one.
    public var heights: [Double] {
        let most = busiest?.seconds ?? 1
        return bars.map { $0.seconds / most }
    }

    /// `days` are the days with listening, none after today; `first` to `last` is the whole range, to come or not.
    init(range: StatsRange, piece: Piece, first: CalendarDay, last: CalendarDay, today: CalendarDay, days: [CalendarDay: Double]) {
        self.range = range
        self.piece = piece
        self.first = first
        self.last = last
        let heard = days.filter { first <= $0.key && $0.key <= last }
        let pieces = Dictionary(grouping: heard) { Self.start(of: piece, with: $0.key) }
        let now = Self.start(of: piece, with: today)
        var starts = [Self.start(of: piece, with: first)]
        while let next = starts.last.map({ Self.next(piece, after: $0) }), next <= last { starts.append(next) }
        bars = starts.map { start in
            let days = pieces[start] ?? []
            return Bar(first: start, seconds: days.reduce(0) { $0 + $1.value }, daysHeard: days.count, isNow: start == now, isAhead: start > today)
        }
        let from = max(first, days.keys.min() ?? first), until = min(last, today)
        average = heard.reduce(0) { $0 + $1.value } / Double(max(from.days(to: until) + 1, 1))
        best = Streak.runs(heard.keys.sorted()).max { ($0.days, $0.end) < ($1.days, $1.end) }
    }

    /// A book's days, however far apart: a bar for each that was heard, and of so many that they don't fit, for each week
    /// or month.
    public init(book: BookDays, today: CalendarDay, firstWeekday: Int, most: Int) {
        func bars(_ piece: Piece) -> [Bar] {
            let now = Self.start(of: piece, with: today, firstWeekday: firstWeekday)
            return Dictionary(grouping: book.days) { Self.start(of: piece, with: $0.key, firstWeekday: firstWeekday) }.sorted { $0.key < $1.key }.map {
                Bar(first: $0, seconds: $1.reduce(0) { $0 + $1.value }, daysHeard: $1.count, isNow: $0 == now, isAhead: false)
            }
        }
        range = nil
        piece = [Piece.day, .week, .month].first { bars($0).count <= most } ?? .year
        self.bars = bars(piece)
        first = book.days.keys.min() ?? today
        last = book.days.keys.max() ?? today
        average = 0
        best = nil
    }

    private static func start(of piece: Piece, with day: CalendarDay, firstWeekday: Int = 1) -> CalendarDay {
        switch piece {
        case .day: day
        case .week: day.adding(-((day.weekday - firstWeekday + 7) % 7))
        case .month: day.month.first
        case .year: CalendarMonth(year: day.year, month: 1).first
        }
    }

    private static func next(_ piece: Piece, after start: CalendarDay) -> CalendarDay {
        switch piece {
        case .day: start.adding(1)
        case .week: start.adding(7)
        case .month: start.month.adding(1).first
        case .year: start.month.adding(12).first
        }
    }
}
