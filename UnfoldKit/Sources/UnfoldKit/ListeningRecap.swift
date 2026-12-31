import Foundation

/// What Profile tells of the listening: how much there was, which books in which month, and a few facts about a year.
///
/// A mark alone tells nothing, for many books are marked by hand. A book was heard to the end when it is marked finished
/// and a third of it was heard: played three times as fast it takes no more.
public struct ListeningRecap: Sendable, Equatable {
    public struct Book: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        /// All that was heard of it, not in this month alone.
        public let seconds: Double
        public let isFinished: Bool
        public let duration: Double
        /// When it was finished, or else heard last.
        let day: CalendarDay
        var isHeardToTheEnd: Bool { isFinished && duration > 0 && seconds >= duration / 3 }
    }

    public struct Month: Sendable, Equatable, Identifiable {
        public let month: CalendarMonth
        public let seconds: Double
        public let days: Int
        /// The one finished or heard last comes first.
        public let books: [Book]
        public var id: CalendarMonth { month }
    }

    public struct Series: Sendable, Equatable {
        public let name: String
        public let books: Int
        public let seconds: Double
        /// The book of it that was finished last, for its cover.
        public let last: String
    }

    /// The facts of one year. One that would say little is nil.
    public struct Year: Sendable, Equatable {
        public let year: Int
        public let series: Series?
        public let book: Book?
        public let day: DayTotal?
        public let run: Streak?
        public var isEmpty: Bool { series == nil && book == nil && day == nil && run == nil }
    }

    public let today: CalendarDay
    public let seconds: Double
    public let days: Int
    /// The first day with listening.
    public let since: CalendarDay?
    /// Heard to the end.
    public let books: Int
    /// Marked finished, and not heard to the end.
    public let onlyMarked: Int
    /// Newest first, those with something heard or a book.
    public let months: [Month]
    public let year: Year

    /// Heard for less, a book was only looked into.
    static let shortest: Double = 600

    /// `books` are the library's by their id, `series` the names of a book's series, and `lastHeard` when a book was heard
    /// last where that is known better than by the server's stamp, which moves when a book is only touched.
    init(stats: ListeningStats, progress: [String: MediaProgress], books: (String) -> BookSummary?, series: (String) -> [String],
         lastHeard: (String) -> Date?, now: Date, timeZone: TimeZone) {
        let today = Self.serverToday(stats, listenersToday: CalendarDay(now, in: timeZone))
        // A day to come is from a device whose clock is wrong.
        let heard = (stats.days ?? [:]).filter { $0.key <= today }
        let items = stats.items ?? []

        let all: [Book] = items.compactMap { item in
            guard !item.isPodcast, let place = progress[item.id] else { return nil }
            let end = place.isFinished ? place.finishedAt.map { Date(timeIntervalSince1970: $0 / 1000) } : nil
            guard let at = end ?? lastHeard(item.id) ?? place.lastUpdate.map({ Date(timeIntervalSince1970: $0 / 1000) }) else { return nil }
            let known = books(item.id)
            return Book(id: item.id, title: known?.title ?? item.title, seconds: item.seconds, isFinished: place.isFinished,
                        duration: [known?.duration, place.duration].compactMap(\.self).first { $0 > 0 } ?? 0, day: min(today, CalendarDay(at, in: timeZone)))
        }
        .sorted { ($0.day, $0.seconds, $0.id) > ($1.day, $1.seconds, $1.id) }
        let toTheEnd = all.filter(\.isHeardToTheEnd)

        self.today = today
        seconds = stats.totalTime ?? heard.values.reduce(0, +)
        days = heard.count
        since = heard.keys.min()
        self.books = toTheEnd.count
        let podcasts = Set(items.filter(\.isPodcast).map(\.id))
        onlyMarked = progress.count { $0.value.isFinished && !podcasts.contains($0.key) } - toTheEnd.count

        let byMonth = Dictionary(grouping: all.filter { $0.seconds >= Self.shortest }, by: \.day.month)
        months = Set(heard.keys.map(\.month)).union(byMonth.keys).sorted(by: >).map { month in
            let times = heard.filter { $0.key.month == month }.values
            return Month(month: month, seconds: times.reduce(0, +), days: times.count, books: byMonth[month] ?? [])
        }

        // A new year has little to tell at first: until three books were heard to the end in it, the one before stays.
        let ends = Dictionary(grouping: toTheEnd, by: \.day.year)
        let shown = ends.filter { $0.value.count >= 3 }.keys.max() ?? heard.keys.max()?.year ?? today.year
        year = Self.facts(of: shown, books: ends[shown] ?? [], days: heard, series: series)
    }

    private static func facts(of year: Int, books: [Book], days heard: [CalendarDay: Double], series: (String) -> [String]) -> Year {
        var bySeries: [String: [Book]] = [:]
        for book in books { for name in Set(series(book.id)) { bySeries[name, default: []].append(book) } }
        let longest = bySeries.map { name, books in Series(name: name, books: books.count, seconds: books.reduce(0) { $0 + $1.seconds }, last: books[0].id) }
            .max { ($0.books, $0.seconds, $1.name) < ($1.books, $1.seconds, $0.name) }
        let days = heard.filter { $0.key.year == year }
        let biggest = days.max { ($0.value, $0.key) < ($1.value, $1.key) }
        let run = Streak.runs(heard.keys.sorted()).filter { $0.end.year == year }.max { ($0.days, $0.end) < ($1.days, $1.end) }
        return Year(year: year,
                    series: longest.flatMap { $0.books >= 2 ? $0 : nil },
                    book: books.count >= 3 ? books.max { $0.duration < $1.duration } : nil,
                    day: days.count >= 7 ? biggest.map { DayTotal(day: $0.key, seconds: $0.value) } : nil,
                    run: run.flatMap { $0.days >= 3 ? $0 : nil })
    }

    /// The server names days by its own clock and doesn't say which day it is on. Its date is the
    /// listener's, or a day either side when they are in other time zones; the day whose listening
    /// adds up to the server's figure for today tells which.
    static func serverToday(_ stats: ListeningStats, listenersToday: CalendarDay) -> CalendarDay {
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

extension StatsModel {
    /// Nil until the server has answered. `store` knows where this device stopped in each book.
    public func recap(library: LibraryModel, browse: BrowseModel?, store: DownloadStore) -> ListeningRecap? {
        guard let stats else { return nil }
        let books = Dictionary(library.books.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // The last sessions, newest first, from every device.
        let recent = Dictionary(stats.recentSessions.compactMap { session in
            session.itemID.flatMap { id in session.updatedAt.map { (id, $0) } }
        }, uniquingKeysWith: { a, _ in a })
        let stops = store.listening.stops()
        return ListeningRecap(stats: stats, progress: library.progress, books: { books[$0] }, series: { id in (browse?.series(of: id) ?? []).compactMap(\.series) },
                              lastHeard: { id in
                                  if let at = recent[id] { return at }
                                  // Where this device stopped is the place still: nobody heard more elsewhere.
                                  guard let stop = stops[id], let place = library.progress[id], abs(stop.place - place.currentTime) < 5 else { return nil }
                                  return stop.at
                              }, now: now(), timeZone: timeZone)
    }
}
