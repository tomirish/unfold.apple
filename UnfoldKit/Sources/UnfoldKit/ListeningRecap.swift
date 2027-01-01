import Foundation

/// What Profile tells of the listening and the books, and the facts about each year for Listening Stats.
///
/// Every book marked finished counts as a book, for many were heard before there was this server. But a mark alone is no
/// listening: it is not among the recent books, and no fact is made of it. For those a book was heard to the end when it
/// is marked finished and a third of it was heard: played three times as fast it takes no more.
public struct ListeningRecap: Sendable, Equatable {
    public struct Book: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let seconds: Double
        public let isFinished: Bool
        public let duration: Double
        /// When it was finished, or else heard last.
        let day: CalendarDay
        var isHeardToTheEnd: Bool { isFinished && duration > 0 && seconds >= duration / 3 }
    }

    /// A book marked finished, heard or not.
    public struct Finished: Sendable, Equatable, Identifiable {
        public let id: String
        /// Nil for one that was only marked and is not in this library: the server tells its mark alone.
        public let title: String?
        /// Nil when the server doesn't say.
        public let day: CalendarDay?
    }

    public struct Series: Sendable, Equatable {
        public let name: String
        public let books: Int
        public let seconds: Double
        /// The book of it that was finished last, for its cover.
        public let lastID: String
    }

    /// The facts of one year, or of all of them. One that would say little is nil, and so is one that can't be known.
    public struct Facts: Sendable, Equatable {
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
    /// All that are marked finished, the last mark first.
    public let finished: [Finished]
    /// The books listened to, the one heard last first.
    public let recent: [Book]
    /// From what was listened to: a book is one when it is marked finished and a third of it was heard, and a series has the time heard.
    public let years: [Int: Facts]
    /// Of every finished book, also one only marked, and with its whole length. Those need the library.
    public let ever: Facts

    /// Heard for less, a book was only looked into.
    static let shortest: Double = 600
    static let mostRecent = 20

    /// `books` are the library's by their id, `series` the first series of a book, and `lastHeard` when a book was heard
    /// last where that is known better than by the server's stamp, which moves when a book is only touched.
    init(stats: ListeningStats, progress: [String: MediaProgress], books: (String) -> BookSummary?, series: (String) -> String?,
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
        let told = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        finished = progress.filter { $0.value.isFinished && told[$0.key]?.isPodcast != true }
            .sorted { ($0.value.finishedAt ?? 0, $0.key) > ($1.value.finishedAt ?? 0, $1.key) }
            .map { id, place in
                Finished(id: id, title: books(id)?.title ?? told[id]?.title,
                         day: place.finishedAt.map { min(today, CalendarDay(Date(timeIntervalSince1970: $0 / 1000), in: timeZone)) })
            }

        // One begun on this device a moment ago, which the server's answer doesn't have yet.
        let new = progress.keys.filter { told[$0] == nil && lastHeard($0) != nil }.compactMap(books).map {
            Book(id: $0.id, title: $0.title, seconds: 0, isFinished: progress[$0.id]?.isFinished == true, duration: $0.duration, day: today)
        }
        func heardAt(_ book: Book) -> Date {
            lastHeard(book.id) ?? (progress[book.id]?.finishedAt ?? progress[book.id]?.lastUpdate).map { Date(timeIntervalSince1970: $0 / 1000) } ?? .distantPast
        }
        // The one they are in is there from its first minute.
        recent = (all + new).map { (book: $0, at: heardAt($0)) }.sorted { ($0.at, $0.book.id) > ($1.at, $1.book.id) }.map(\.book).enumerated()
            .filter { $1.seconds >= Self.shortest || $0 == 0 && !$1.isFinished }.prefix(Self.mostRecent).map(\.element)

        let ends = Dictionary(grouping: toTheEnd, by: \.day.year)
        let byYear = Dictionary(grouping: heard, by: \.key.year)
        years = Dictionary(uniqueKeysWithValues: Set(byYear.keys).union(ends.keys).map { year in
            (year, Facts(books: ends[year] ?? [], days: byYear[year] ?? [], series: series) { $0.seconds })
        })
        // One the library doesn't have any more is no record: nobody could say how long it was.
        ever = Facts(books: finished.compactMap { book in
            books(book.id).map { Book(id: $0.id, title: $0.title, seconds: 0, isFinished: true, duration: $0.duration, day: book.day ?? today) }
        }, days: heard.map(\.self), series: series) { $0.duration }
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

private extension ListeningRecap.Facts {
    /// `books` are finished, the last one first, and `length` is how long one makes its series.
    init(books: [ListeningRecap.Book], days: [(key: CalendarDay, value: Double)], series: (String) -> String?, length: (ListeningRecap.Book) -> Double) {
        var bySeries: [String: [ListeningRecap.Book]] = [:]
        for book in books { if let name = series(book.id) { bySeries[name, default: []].append(book) } }
        let longest = bySeries.map { name, books in
            ListeningRecap.Series(name: name, books: books.count, seconds: books.reduce(0) { $0 + length($1) }, lastID: books[0].id)
        }.max { ($0.seconds, $0.books, $1.name) < ($1.seconds, $1.books, $0.name) }
        let biggest = days.max { ($0.value, $0.key) < ($1.value, $1.key) }
        let run = Streak.runs(days.map(\.key).sorted()).max { ($0.days, $0.end) < ($1.days, $1.end) }
        self.init(series: longest.flatMap { $0.books >= 2 ? $0 : nil },
                  book: books.count >= 3 ? books.max { $0.duration < $1.duration }.flatMap { $0.duration > 0 ? $0 : nil } : nil,
                  day: days.count >= 7 ? biggest.map { DayTotal(day: $0.key, seconds: $0.value) } : nil,
                  run: run.flatMap { $0.days >= 3 ? $0 : nil })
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
        return ListeningRecap(stats: stats, progress: library.progress, books: { books[$0] }, series: { browse?.series(of: $0).first?.series },
                              lastHeard: { id in
                                  if let at = recent[id] { return at }
                                  // Where this device stopped is the place still: nobody heard more elsewhere.
                                  guard let stop = stops[id], let place = library.progress[id], abs(stop.place - place.currentTime) < 5 else { return nil }
                                  return stop.at
                              }, now: now(), timeZone: timeZone)
    }
}
