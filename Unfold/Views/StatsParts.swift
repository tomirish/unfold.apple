import SwiftUI
import UnfoldKit

// The pieces of Listening Stats.

/// The range's name, the time heard and on how many days, and the way to the ones before and after.
struct RangeHeading: View {
    let summary: ListeningSummary
    let total: RangeTotal
    let back: Int
    let hasEarlier: Bool
    let hasLater: Bool
    let go: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 0) {
                figures.frame(maxWidth: .infinity, alignment: .leading)
                if total.range != .all {
                    arrow("chevron.left", "Earlier", to: back + 1, isOn: hasEarlier)
                    arrow("chevron.right", "Later", to: back - 1, isOn: hasLater)
                }
            }
            // Under the arrows, as wide as the page: on two lines it would push the book down.
            if let line = total.line(summary, back: back) {
                Text(line).font(.subheadline).foregroundStyle(.secondary)
            } else if total.seconds == 0, back == 0, let range = total.range, let last = summary.lastHeard(in: range), let other = summary.total(of: range, back: last) {
                // Nothing in it yet: the last one that has something is a tap away.
                Button("See \(other.titleInText(summary)), \(DurationText.length(other.seconds))") { go(last) }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
                    .accessibilityLabel("See \(other.titleInText(summary)), \(DurationText.spoken(other.seconds))")
            }
        }
        .padding(.leading, 4)
    }

    private func arrow(_ symbol: String, _ name: String, to other: Int, isOn: Bool) -> some View {
        Button { go(other) } label: { Image(systemName: symbol).font(.title3.weight(.semibold)).frame(minWidth: 44, minHeight: 44) }
            .buttonStyle(.borderless)
            .disabled(!isOn)
            .accessibilityLabel(name)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var figures: some View {
        let days = "on \(count(total.daysHeard, "day"))", nothing = back == 0 ? "Nothing yet" : "No listening"
        return VStack(alignment: .leading, spacing: 2) {
            Text(total.title(summary)).font(.title2.bold())
            Text(total.seconds > 0 ? "\(DurationText.length(total.seconds)) \(days)" : nothing)
                .accessibilityLabel(total.seconds > 0 ? "\(DurationText.spoken(total.seconds)) \(days)" : nothing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A book in place of the range: its name, which opens its page, all its time and from when to when.
struct BookHeading: View {
    let book: DayBook
    /// Nil while the server looks.
    let total: RangeTotal?
    /// Whether the first days are among them.
    let isWhole: Bool
    let today: CalendarDay
    let error: ABSError?
    /// Nil for one that has no page.
    let open: (() -> Void)?
    let retry: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let open {
                Button(action: open) { name(isLink: true) }.buttonStyle(.plain).accessibilityHint("Opens the book")
            } else {
                name(isLink: false)
            }
            if let error {
                Text(error.message).font(.subheadline)
                RetryButton(retry: retry).buttonStyle(.borderless).font(.subheadline)
            } else if let total {
                let days = "on \(count(total.daysHeard, "day"))"
                Text(total.seconds > 0 ? "\(DurationText.length(total.seconds)) \(days)" : "No listening")
                    .accessibilityLabel(total.seconds > 0 ? "\(DurationText.spoken(total.seconds)) \(days)" : "No listening")
                if total.seconds > 0 { Text(Self.span(total, isWhole: isWhole, today: today)).font(.subheadline).foregroundStyle(.secondary) }
            } else {
                LoadingBooks(words: "Asking your server for its days")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 4)
    }

    private func name(isLink: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(book.title).font(.title2.bold()).lineLimit(2)
            if isLink { Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.tertiary).accessibilityHidden(true) }
        }
        .contentShape(.rect)
        .accessibilityAddTraits(.isHeader)
    }

    /// "October 29 to November 2", with the years when it isn't all in this one.
    static func span(_ total: RangeTotal, isWhole: Bool, today: CalendarDay) -> String {
        let isThisYear = total.first.year == today.year && total.last.year == today.year
        func words(_ day: CalendarDay) -> String { isThisYear ? day.wordsInYear : day.wordsWithYear }
        guard isWhole else { return "Since \(words(total.first)). What was before is too far back to show." }
        return total.first == total.last ? words(total.first) : "\(words(total.first)) to \(words(total.last))"
    }
}

/// Figures beside each other, or as plain rows.
struct Figures: View {
    let rows: [Tile]
    let isInARow: Bool

    var body: some View {
        if isInARow, !rows.isEmpty {
            Card {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        VStack(spacing: 2) {
                            Text(row.value).font(.headline).lineLimit(1)
                            Text(row.name).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                        }
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.name), \(row.spoken)")
                    }
                }
            }
        } else if !rows.isEmpty {
            Card {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 { Divider() }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) {
                                Text(row.name)
                                Spacer(minLength: 0)
                                Text(row.value).fontWeight(.semibold)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.name)
                                Text(row.value).fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.name), \(row.spoken)")
                    }
                }
            }
        }
    }
}

/// The bars for the largest text: one under another, newest first.
struct BarList: View {
    let total: RangeTotal
    let selected: CalendarDay?
    let tap: ((RangeTotal.Bar) -> Void)?
    let detail: (CalendarDay) -> DayDetail

    var body: some View {
        let most = max(total.busiest?.seconds ?? 0, 1)
        Card {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(total.bars.filter { !$0.isAhead }.reversed()) { bar in
                    Button { tap?(bar) } label: { row(bar, most: most) }
                        .buttonStyle(.plain)
                        .disabled(tap == nil)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(bar.name(total))
                        .accessibilityValue(bar.seconds > 0 ? DurationText.spoken(bar.seconds) : "no listening")
                        .accessibilityAddTraits(tap == nil ? [] : .isButton)
                    if bar.first == selected { detail(bar.first) }
                }
            }
        }
    }

    private func row(_ bar: RangeTotal.Bar, most: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(bar.isNow && total.range == .week ? "Today" : bar.name(total))
            Text(DurationText.short(bar.seconds)).font(.subheadline).foregroundStyle(.secondary)
            GeometryReader { geometry in
                Capsule().fill(.tint).frame(width: geometry.size.width * bar.seconds / most)
            }
            .frame(height: 8)
        }
        .contentShape(Rectangle())
    }
}

/// The five heard most, with their covers. A podcast says that it is one.
struct HeardMost: View {
    let items: [ListenedItem]
    let client: ABSClient
    let columns: Int
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if let most = items.first?.seconds {
            SectionTitle("Heard Most")
            Card {
                // Two columns show four, so the last row is full.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .top), count: columns), spacing: 14) {
                    ForEach(columns == 1 ? items : Array(items.prefix(4))) { item in
                        row(item, share: item.seconds / most)
                    }
                }
            }
        }
    }

    private func row(_ item: ListenedItem, share: Double) -> some View {
        let isLarge = type.isAccessibilitySize
        // In half a page there is less room beside the time.
        let bar = Capsule().fill(.tint).frame(width: max(6, (columns == 1 ? 130 : 90) * share), height: 7)
        let time = Text(DurationText.length(item.seconds)).font(.subheadline).foregroundStyle(.secondary)
        return HStack(spacing: 14) {
            CoverView(bookID: item.id, client: client, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.body.weight(.semibold)).lineLimit(isLarge ? nil : 2)
                if item.isPodcast { Text("Podcast").font(.caption).foregroundStyle(.secondary) }
                if isLarge {
                    time
                    bar
                } else {
                    HStack(spacing: 10) {
                        bar
                        time.lineLimit(1).fixedSize()
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.title, item.isPodcast ? "podcast" : "", item.author, DurationText.spoken(item.seconds),
                             share == 1 ? "heard most" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// A book heard in the range, with its time in it. A tap shows its own days, and another one the range again.
struct HeardCover: View {
    let book: DayBook
    let isSelected: Bool
    let library: LibraryModel
    let client: ABSClient
    let tap: () -> Void

    private var duration: Double { library.books.first { $0.id == book.id }?.duration ?? library.progress[book.id]?.duration ?? 0 }

    var body: some View {
        Button(action: tap) {
            VStack(spacing: 5) {
                Square { CoverView(bookID: book.id, client: client, size: $0) }
                    .overlay(alignment: .bottom) {
                        CoverPlace(book: BookSummary(id: book.id, title: book.title, author: "", duration: duration), library: library, saysDownloaded: false)
                    }
                    .overlay { if isSelected { RoundedRectangle(cornerRadius: 11).stroke(.tint, lineWidth: 3).padding(-4) } }
                Text(DurationText.length(book.seconds)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.5)
            }
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([book.title, book.isPodcast ? "podcast" : "", DurationText.spoken(book.seconds), library.progress[book.id]?.isFinished == true ? "finished" : ""]
                .filter { !$0.isEmpty }.joined(separator: ", "))
        }
        .buttonStyle(.plain)
        .accessibilityHint(isSelected ? "Shows all books again" : "Shows the days it was heard")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A fact about a year.
struct Fact: Equatable {
    let title: String
    /// A book's cover, or else a symbol.
    var bookID: String?
    var symbol = ""
    let name: String
    let detail: String
    let spoken: String

    static func all(_ year: ListeningRecap.Year, today: CalendarDay) -> [Fact] {
        var facts: [Fact] = []
        if let series = year.series {
            // In whole hours once there is one.
            let books = count(series.books, "book"), time = series.seconds < 3600 ? series.seconds : (series.seconds / 3600).rounded(.down) * 3600
            facts.append(Fact(title: "Longest Series", bookID: series.last, name: series.name, detail: "\(books) · \(DurationText.length(time))", spoken: "\(books), \(DurationText.spoken(time))"))
        }
        if let book = year.book {
            facts.append(Fact(title: "Longest Book", bookID: book.id, name: book.title, detail: DurationText.length(book.duration), spoken: DurationText.spoken(book.duration)))
        }
        if let day = year.day {
            facts.append(Fact(title: "Biggest Day", symbol: "calendar", name: day.day.wordsInYear, detail: DurationText.length(day.seconds), spoken: DurationText.spoken(day.seconds)))
        }
        if let run = year.run {
            let end = "in a row, " + (run.end >= today.adding(-1) ? "up to now" : "to \(run.end.shortInYear)")
            facts.append(Fact(title: "Best Run", symbol: "flame", name: count(run.days, "day"), detail: end, spoken: end))
        }
        return facts
    }
}

struct FactGrid: View {
    let facts: [Fact]
    let perRow: Int
    let client: ABSClient

    var body: some View {
        if !facts.isEmpty {
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                ForEach(Array(stride(from: 0, to: facts.count, by: perRow)), id: \.self) { first in
                    GridRow { ForEach(facts[first..<min(facts.count, first + perRow)], id: \.title) { FactCard(fact: $0, client: client) } }
                }
            }
        }
    }
}

private struct FactCard: View {
    let fact: Fact
    let client: ABSClient

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let id = fact.bookID {
                    CoverView(bookID: id, client: client, size: 40)
                } else {
                    Image(systemName: fact.symbol).foregroundStyle(.tint)
                }
                Text(fact.title).font(.caption).foregroundStyle(.secondary)
            }
            // The name has the whole width: beside the cover a long word would be broken in two.
            VStack(alignment: .leading, spacing: 2) {
                Text(fact.name).font(.headline).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Text(fact.detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        // The two beside each other are as high as the higher one.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.card, in: .rect(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(fact.title), \(fact.name), \(fact.spoken)")
    }
}

// MARK: Words

extension StatsRange {
    var name: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .all: "All Time"
        }
    }
}

extension RangeTotal {
    /// "This Week", "Nov 8 – 14", "December", "December 2025", "2026", "All Time"
    func title(_ summary: ListeningSummary) -> String {
        let today = summary.today
        switch range {
        case .week:
            if first <= today, today <= last { return "This Week" }
            if last.adding(7) >= today { return "Last Week" }
            let days = Date.IntervalFormatStyle(date: .omitted, time: .omitted, locale: .autoupdatingCurrent, calendar: CalendarMonth.calendar, timeZone: .gmt).month(.abbreviated).day()
            return (first.date..<last.date).formatted(first.year == today.year && last.year == today.year ? days : days.year())
        case .month: return first.year == today.year ? first.month.name : "\(first.month.name) \(String(first.year))"
        case .year: return String(first.year)
        case .all, nil: return StatsRange.all.name
        }
    }

    func titleInText(_ summary: ListeningSummary) -> String {
        let title = title(summary)
        return title == "Last Week" ? "last week" : title
    }

    /// The gray line: "1 h 28 min less than last week by Thursday", or since when there is listening.
    func line(_ summary: ListeningSummary, back: Int) -> String? {
        if range == .all { return summary.since.map { "Since \($0.date.formatted(.gregorian.month(.wide).day().year()))" } }
        guard seconds > 0 else { return nil }
        guard let comparison = summary.comparison(of: range ?? .all, back: back) else { return "Your first \((range ?? .all).name.lowercased())" }
        let before = first.adding(-1), until = comparison.until
        let other = switch range {
        case .week: back == 0 ? "last week" : "the week before"
        case .month: before.month.name
        case .year, .all, nil: String(before.year)
        }
        let end = switch range {
        case .week: until.map { " by \($0.date.formatted(.gregorian.weekday(.wide)))" }
        case .month: until.map { " by the \(ordinal($0.day))" }
        case .year, .all, nil: until.map { " by \($0.date.formatted(.gregorian.month(.wide).day()))" }
        }
        let than = other + (end ?? "")
        guard abs(comparison.more) >= 60 else { return "As much as \(than)" }
        return "\(DurationText.length(abs(comparison.more))) \(comparison.more > 0 ? "more" : "less") than \(than)"
    }

    private func ordinal(_ day: Int) -> String {
        switch day {
        case 1, 21, 31: "\(day)st"
        case 2, 22: "\(day)nd"
        case 3, 23: "\(day)rd"
        default: "\(day)th"
        }
    }

    /// Whether the bars have their times over them, where they fit. The days of a month are too thin.
    var hasTimes: Bool { range != .month }

    /// The listening a day, the highest bar, and the days in a row: up to now in a week or a month that is not over, else
    /// the best ones.
    func figures(_ summary: ListeningSummary) -> [Tile] {
        var rows: [Tile] = []
        if seconds > 0 { rows.append(Tile(length: average, name: "Average a Day")) }
        if let busiest {
            let name = "Most, \(range == .month ? busiest.first.shortText(near: summary.today) : busiest.name(self))"
            rows.append(piece == .day ? Tile(length: busiest.seconds, name: name) : Tile(hours: busiest.seconds, name: name))
        }
        if range == .week || range == .month, first <= summary.today, summary.today <= last {
            if let streak = summary.streak, streak > 0 { rows.append(Tile(value: "\(streak)", name: "Days in a Row")) }
        } else if let best {
            let isOn = best.end >= summary.today.adding(-1), isShort = range == .week || range == .month
            rows.append(Tile(value: count(best.days, "day"), name: isShort ? "Best Run" : isOn ? "Best Run, up to now" : "Best Run, ended \(best.end.shortText(near: summary.today))"))
        }
        return rows
    }
}

extension RangeTotal.Bar {
    /// "Wednesday", "December 23", "December", "2025"
    func name(_ total: RangeTotal) -> String {
        switch total.piece {
        case .day: total.range == .week ? first.date.formatted(.gregorian.weekday(.wide)) : first.date.formatted(.gregorian.month(.wide).day())
        case .week: "Week of \(first.wordsInYear)"
        case .month: first.month.name
        case .year: String(first.year)
        }
    }

    /// Under the bar. In a month only a few have one: the ends of both pages, and today.
    func label(_ total: RangeTotal) -> String? {
        switch total.piece {
        case .day where total.range == nil, .week: first.shortInYear
        case .month where total.range == nil: first.month.shortName
        case .month: String(first.month.shortName.prefix(1))
        case .year: String(first.year)
        case .day where total.range == .week: isNow ? "Today" : first.weekdayText
        case .day: isNow || labelled(total).contains(first.day) ? String(first.day) : nil
        }
    }

    private func labelled(_ total: RangeTotal) -> [Int] {
        let last = total.bars.count, left = (last + 1) / 2, now = total.bars.first(where: \.isNow)?.first.day
        // Today's own number needs the room beside it.
        return [1, 8, left, left + 1, 24, last].filter { day in now.map { abs($0 - day) > 2 } ?? true }
    }

    /// Over the bar.
    func time(_ total: RangeTotal, isTight: Bool = false) -> String {
        let time = total.piece != .day && seconds >= 3600 ? "\(Int(seconds / 3600)) h" : DurationText.brief(seconds)
        return isTight ? time.filter { !$0.isWhitespace } : time
    }

    /// The day with its date, the month with its year.
    func fullName(_ total: RangeTotal) -> String {
        switch total.piece {
        case .day: first.date.formatted(.gregorian.weekday(.abbreviated).month(.abbreviated).day())
        case .week: name(total)
        case .month: "\(first.month.name) \(String(first.year))"
        case .year: String(first.year)
        }
    }
}

/// A figure and what it is.
struct Tile {
    let value: String
    let spoken: String
    let name: String

    init(value: String, spoken: String? = nil, name: String) {
        self.value = value
        self.spoken = spoken ?? value
        self.name = name
    }

    init(time: Double, name: String) {
        self.init(value: DurationText.short(time), spoken: DurationText.spoken(time), name: name)
    }

    init(length time: Double, name: String) {
        self.init(value: DurationText.length(time), spoken: DurationText.spoken(time), name: name)
    }

    /// A long time, in whole hours once there is one.
    init(hours time: Double, name: String) {
        if time < 3600 {
            self.init(time: time, name: name)
        } else {
            self.init(value: "\(Int(time / 3600)) h", spoken: count(Int(time / 3600), "hour"), name: name)
        }
    }
}
