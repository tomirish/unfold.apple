import SwiftUI
import UnfoldKit

/// The signed-in person's listening in a week, a month, a year or all of it: one switch, and the whole page
/// follows. The time stands as bars on an open book; then the books finished and a few figures. All of it is
/// the server's record, from every device.
struct StatsView: View {
    let client: ABSClient
    let library: LibraryModel
    /// Whether its tab is the one shown: opened again, the book opens again.
    let isOpen: Bool
    /// Opens a book's page on top of this one.
    let open: (String) -> Void
    /// Opens what was heard lately. Nil on the Mac, which has no such row.
    let openRecent: (() -> Void)?
    @State private var model: StatsModel
    @State private var opening: BookOpening
    @State private var turn: SoundWaveTurn
    /// What the book showed before the range was changed.
    @State private var leaving: RangeTotal?
    /// How many weeks, months or years before the present one is shown.
    @State private var back = 0
    @State private var leaf: BookLeaf?
    @State private var pageTurn = PageTurn()
    /// The day that was tapped, for its books.
    @State private var selected: CalendarDay?
    @State private var place = BookPlace()
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(client: ABSClient, library: LibraryModel, model: StatsModel? = nil, isOpen: Bool = true,
         opening: BookOpening = BookOpening(), turn: SoundWaveTurn = SoundWaveTurn(),
         open: @escaping (String) -> Void = { _ in }, openRecent: (() -> Void)? = nil) {
        self.client = client
        self.library = library
        self.isOpen = isOpen
        self.open = open
        self.openRecent = openRecent
        _model = State(initialValue: model ?? StatsModel(api: client))
        _opening = State(initialValue: opening)
        _turn = State(initialValue: turn)
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 14) {
                    if let summary = model.summary, !summary.isEmpty, !summary.isUnreadable {
                        if let error = model.error { StatsNotice(error: error) { await model.load() } }
                        pieces(summary, reader: reader)
                        if let openRecent { RecentRow(open: openRecent) }
                    }
                }
                // As wide as the page offers, and never as wide as what is in it: the book has the width measured
                // here, and a page that got narrower would stay as wide as its old book.
                .frame(minWidth: 0, maxWidth: .infinity)
                .onGeometryChange(for: CGRect.self) { CGRect(x: $0.frame(in: .global).minX, y: 0, width: $0.size.width, height: 0) } action: { place = BookPlace($0) }
                .padding(.horizontal)
                .padding(.bottom, 24)
                .frame(maxWidth: 1000)
                // Full width with nothing in it too: the messages over it are as wide as it is.
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.page)
        .overlay {
            if let summary = model.summary {
                if summary.isEmpty {
                    ContentUnavailableView("No Listening Yet", systemImage: "chart.bar",
                                           description: Text("Listen to a book and your time shows up here."))
                } else if summary.isUnreadable {
                    ContentUnavailableView("No Stats Here", systemImage: "chart.bar",
                                           description: Text("Your server didn't send any listening stats."))
                }
            } else if let error = model.error {
                CantLoad(title: "Can't Load Stats", error: error) { await model.load() }
            } else {
                ProgressView("Loading your listening")
            }
        }
        .navigationTitle("Stats")
        #if os(iOS)
        .toolbarTitleDisplayMode(.inlineLarge)
        #endif
        .task { await model.open() }
        .refreshable { await model.load() }
        .task(id: Asked(month: monthToAskFor, source: ObjectIdentifier(model.dayBooks))) {
            // The month passed on the way to another one is not asked for: each answer costs the server a lot.
            guard let month = monthToAskFor, (try? await Task.sleep(for: .milliseconds(back == 0 ? 0 : 400))) != nil else { return }
            await model.dayBooks.load(month)
        }
        .onChange(of: isOpen) {
            guard isOpen else { return }
            leaving = nil
            back = 0
            selected = nil
            pageTurn.stop()
            opening.close()
            turn.play()
        }
    }

    @ViewBuilder private func pieces(_ summary: ListeningSummary, reader: ScrollViewProxy) -> some View {
        let isLarge = type.isAccessibilitySize, isWide = place.width >= 628 && !isLarge
        if let total = summary.total(of: model.range, back: back) {
            if isWide {
                HStack(alignment: .top, spacing: 0) {
                    heading(summary, total).frame(width: place.crease, alignment: .leading)
                    rangeSwitch.padding(.leading, 18)
                }
            } else {
                rangeSwitch
                heading(summary, total)
            }
            if isLarge {
                BarList(total: total, selected: selected, tap: { tap($0, in: summary) }) { detail($0, in: total) }
            } else {
                StatsBookView(summary: summary, total: total, leaving: leaving, opening: opening, turn: turn, leaf: leaf, pageTurn: pageTurn, place: place,
                              selected: selected) { tap($0, in: summary) }
                    #if os(iOS)
                    .gesture(PageSwipe { step($0 ? 1 : -1, in: summary) != nil } moved: { hold($0, $1, in: summary) } ended: { letGo($0, $1, $2, in: summary) })
                    #endif
            }
            // Its own for each range: a wall that was unfolded doesn't stay so in another one.
            let finished = FinishedBooks(summary: summary, finished: total.finished ?? [], client: client, library: library, reader: reader).id(total.first)
            let figures = FigureRows(rows: total.figures(summary))
            if total.range == .month {
                if isWide {
                    HStack(alignment: .top, spacing: 14) {
                        calendar(total, summary, hasDetail: false).frame(width: place.crease - 7)
                        VStack(spacing: 14) {
                            // Beside the calendar, not under its week: there it would be off the screen.
                            if let selected { Card { detail(selected, in: total) } }
                            figures
                            finished
                        }
                    }
                } else {
                    calendar(total, summary, hasDetail: !isLarge)
                    finished
                    figures
                }
            } else {
                if let selected, !isLarge { Card { detail(selected, in: total) } }
                finished
                if total.range == .all { HeardMost(items: summary.top, client: client, columns: isWide ? 2 : 1) }
                figures
            }
        } else {
            FinishedBooks(summary: summary, finished: summary.finished ?? [], client: client, library: library, reader: reader)
            HeardMost(items: summary.top, client: client, columns: isWide ? 2 : 1)
            FigureRows(rows: [summary.todaySeconds.map { Tile(length: $0, name: "Today") }, summary.total.map { Tile(length: $0, name: "All Time") }].compactMap(\.self))
        }
    }

    private var rangeSwitch: some View {
        Picker("Range", selection: Binding { model.range } set: { pick($0) }) {
            ForEach(StatsRange.allCases, id: \.self) { Text($0.name) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.top, 4)
    }

    /// The week, month or year with the last day on show: the present one stays the present one, and an old year
    /// goes on to its own December.
    private func pick(_ range: StatsRange) {
        guard range != model.range, let summary = model.summary, let total = summary.total(of: model.range, back: back) else { return }
        show(range, with: min(total.last, summary.today), in: summary)
    }

    private func show(_ range: StatsRange, with day: CalendarDay, in summary: ListeningSummary) {
        leaving = summary.total(of: model.range, back: back)
        pageTurn.stop()
        turn.play()
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) {
            selected = nil
            back = summary.back(to: day, in: range)
            model.pick(range)
        }
    }

    // MARK: A day and its books

    private struct Asked: Equatable {
        let month: CalendarMonth?
        let source: ObjectIdentifier
    }

    private var monthToAskFor: CalendarMonth? {
        model.range == .month ? model.summary?.total(of: .month, back: back)?.first.month : selected?.month
    }

    /// A year shows itself, and so does a month. A day tells its books, until it is tapped again.
    private func tap(_ bar: RangeTotal.Bar, in summary: ListeningSummary) {
        switch summary.total(of: model.range, back: back)?.piece {
        case .year: show(.year, with: bar.first, in: summary)
        case .month: show(.month, with: bar.first, in: summary)
        case .day where bar.seconds > 0 || selected != nil: select(bar.seconds > 0 && bar.first != selected ? bar.first : nil)
        default: break
        }
    }

    private func select(_ day: CalendarDay?) { withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { selected = day } }

    private func detail(_ day: CalendarDay, in total: RangeTotal) -> DayDetail {
        let finished = (total.finished ?? []).filter { model.summary?.day(of: $0) == day }
        return DayDetail(day: day, seconds: total.bars.first { $0.first == day }?.seconds ?? 0, books: model.dayBooks, finished: Set(finished.map(\.id)), client: client,
                         isThere: { library.mayHave($0) }, open: open)
    }

    private func calendar(_ total: RangeTotal, _ summary: ListeningSummary, hasDetail: Bool) -> some View {
        MonthCalendar(month: summary.total(of: total.first.month), today: summary.today, books: model.dayBooks, selected: selected, client: client) {
            select($0 == selected ? nil : $0)
        } detail: { hasDetail ? detail($0, in: total) : nil }
    }

    // MARK: Other weeks, months and years

    private var moves: Bool { !reduceMotion && !hasVoiceOver }

    private func heading(_ summary: ListeningSummary, _ total: RangeTotal) -> some View {
        RangeHeading(summary: summary, total: total, back: back, hasEarlier: step(1, in: summary) != nil, hasLater: step(-1, in: summary) != nil) { go(to: $0, in: summary) }
    }

    /// The one before this one, or after it with -1. Nil when there is none.
    private func step(_ step: Int, in summary: ListeningSummary) -> RangeTotal? {
        guard model.range != .all, step > 0 ? summary.hasEarlier(than: back, in: model.range) : back > 0 else { return nil }
        return summary.total(of: model.range, back: back + step)
    }

    private func turn(to other: RangeTotal, isEarlier: Bool, in summary: ListeningSummary) {
        guard let total = summary.total(of: model.range, back: back) else { return }
        leaf = isEarlier ? BookLeaf(earlier: other, later: total) : BookLeaf(earlier: total, later: other)
        turn.stop()
    }

    private func show(_ back: Int) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) {
            selected = nil
            self.back = back
        }
    }

    private func go(to back: Int, in summary: ListeningSummary) {
        guard back != self.back, let other = summary.total(of: model.range, back: back) else { return }
        let isEarlier = back > self.back
        if moves {
            turn(to: other, isEarlier: isEarlier, in: summary)
            pageTurn.letGo(from: isEarlier ? 0 : 1, toEarlier: isEarlier)
        }
        show(back)
    }

    #if os(iOS)
    /// The page follows the finger: over the whole book is over the whole way.
    private func share(_ isEarlier: Bool, _ way: CGFloat) -> Double { (isEarlier ? 0 : 1) + way / (place.width * 0.8) }

    private func hold(_ isEarlier: Bool, _ way: CGFloat, in summary: ListeningSummary) {
        guard moves, opening.isOpen else { return }
        if pageTurn.isStill || pageTurn.isTurning, let other = step(isEarlier ? 1 : -1, in: summary) { turn(to: other, isEarlier: isEarlier, in: summary) }
        pageTurn.hold(at: share(isEarlier, way))
    }

    private func letGo(_ isEarlier: Bool, _ way: CGFloat, _ speed: CGFloat, in summary: ListeningSummary) {
        let toEarlier = PageTurn.goesToEarlier(from: share(isEarlier, way), speed: speed / (place.width * 0.8))
        if moves, opening.isOpen { pageTurn.letGo(toEarlier: toEarlier) }
        if toEarlier == isEarlier, step(isEarlier ? 1 : -1, in: summary) != nil { show(back + (isEarlier ? 1 : -1)) }
    }
    #endif

}

func count(_ number: Int, _ thing: String) -> String { number == 1 ? "1 \(thing)" : "\(number) \(thing)s" }

// MARK: The pieces

/// The range's name, the time heard and on how many days, and the way to the ones before and after.
private struct RangeHeading: View {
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
            } else if total.seconds == 0, back == 0, let last = summary.lastHeard(in: total.range), let other = summary.total(of: total.range, back: last) {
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

/// Figures as plain rows.
private struct FigureRows: View {
    let rows: [Tile]

    var body: some View {
        if !rows.isEmpty {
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

// MARK: A range in words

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
        case .all: return range.name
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
        guard let comparison = summary.comparison(of: range, back: back) else { return "Your first \(range.name.lowercased())" }
        let before = first.adding(-1), until = comparison.until
        let other = switch range {
        case .week: back == 0 ? "last week" : "the week before"
        case .month: before.month.name
        case .year, .all: String(before.year)
        }
        let end = switch range {
        case .week: until.map { " by \($0.date.formatted(.gregorian.weekday(.wide)))" }
        case .month: until.map { " by the \(ordinal($0.day))" }
        case .year, .all: until.map { " by \($0.date.formatted(.gregorian.month(.wide).day()))" }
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

    /// The listening a day, the highest bar, and the days in a row: up to now in a week or a month, the best
    /// ones in a longer time.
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
            let isOn = best.end >= summary.today.adding(-1)
            rows.append(Tile(value: count(best.days, "day"), name: isOn ? "Best Run, up to now" : "Best Run, ended \(best.end.shortText(near: summary.today))"))
        }
        return rows
    }
}

extension RangeTotal.Bar {
    /// "Wednesday", "December 23", "December", "2025"
    func name(_ total: RangeTotal) -> String {
        switch total.piece {
        case .day: total.range == .week ? first.date.formatted(.gregorian.weekday(.wide)) : first.date.formatted(.gregorian.month(.wide).day())
        case .month: first.month.name
        case .year: String(first.year)
        }
    }

    /// Under the bar. In a month only a few have one: the ends of both pages, and today.
    func label(_ total: RangeTotal) -> String? {
        switch total.piece {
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

/// The bars for the largest text: one under another, newest first.
private struct BarList: View {
    let total: RangeTotal
    let selected: CalendarDay?
    let tap: (RangeTotal.Bar) -> Void
    let detail: (CalendarDay) -> DayDetail

    var body: some View {
        let most = max(total.busiest?.seconds ?? 0, 1)
        Card {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(total.bars.filter { !$0.isAhead }.reversed()) { bar in
                    Button { tap(bar) } label: { row(bar, most: most) }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(bar.name(total))
                        .accessibilityValue(bar.seconds > 0 ? DurationText.spoken(bar.seconds) : "no listening")
                        .accessibilityAddTraits(.isButton)
                    // A month has its calendar for that.
                    if bar.first == selected, total.range == .week { detail(bar.first) }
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
private struct HeardMost: View {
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

/// The books finished in the range: a folded strip of their covers, and unfolded a wall with the dates. Books
/// that fill no more than a row stand unfolded. Not there until one is finished.
private struct FinishedBooks: View {
    let summary: ListeningSummary
    let finished: [CompletedBook]
    let client: ABSClient
    let library: LibraryModel
    let reader: ScrollViewProxy
    /// A phone's, until the first layout tells.
    @State private var width: CGFloat = 370
    @State private var showsAll = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !finished.isEmpty {
            // Inside the card's margins.
            let row = CoverWall.perRow(in: width - 32, atLeast: type.isAccessibilitySize ? 120 : 68)
            let folds = finished.count > row
            SectionTitle(text: "\(count(finished.count, "Book")) Finished") {
                if folds { toggle.font(.body) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .id(Self.top)
            if folds, !showsAll {
                strip(finished)
            } else {
                wall(finished, row: row)
            }
        }
    }

    private static let top = "finished books"

    private var toggle: some View {
        Button(showsAll ? "Show Less" : "Show All") { withAnimation(reduceMotion ? nil : .smooth) { showsAll.toggle() } }
            .buttonStyle(.borderless)
            // Shorter than where it was scrolled to: back to the strip, not past the end. Only once it is
            // shorter: a jump in the same step has no effect.
            .onChange(of: showsAll) { if !showsAll { reader.scrollTo(Self.top, anchor: .top) } }
    }

    private func strip(_ finished: [CompletedBook]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // To the page's edges, where it goes on.
            FoldedStripView(bookIDs: finished.map(\.id), client: client)
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .padding(.horizontal, -16)
            HStack {
                Text("\(date(finished[0])), \(title(finished[0]))").lineLimit(type.isAccessibilitySize ? 3 : 1)
                Spacer(minLength: 12)
                if !type.isAccessibilitySize { Text("back to \(date(finished[finished.count - 1]))").fixedSize() }
            }
            .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Last, \(spoken(finished[0]))")
        }
    }

    private func wall(_ finished: [CompletedBook], row: Int) -> some View {
        Card {
            VStack(spacing: 16) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: CoverWall.gap, alignment: .top), count: row), spacing: 14) {
                    ForEach(finished) { book in
                        VStack(spacing: 5) {
                            SquareCover(bookID: book.id, client: client)
                            Text(date(book)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(spoken(book))
                    }
                }
                // The one at the title is screens away from here.
                if finished.count > 2 * row { toggle.frame(maxWidth: .infinity, minHeight: 44) }
            }
        }
    }

    private func date(_ book: CompletedBook) -> String { summary.day(of: book).shortText(near: summary.today) }

    private func spoken(_ book: CompletedBook) -> String {
        "\(title(book)), finished \(summary.day(of: book).longText(near: summary.today))"
    }

    private func title(_ book: CompletedBook) -> String {
        summary.titles[book.id] ?? library.books.first { $0.id == book.id }?.title ?? "A book"
    }
}

enum CoverWall {
    static let gap: CGFloat = 12

    /// As many covers of this width as fit beside each other, and they share what is left.
    static func perRow(in width: CGFloat, atLeast cover: CGFloat) -> Int {
        max(1, Int((width + gap) / (cover + gap)))
    }
}

private struct RecentRow: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Card {
                HStack {
                    Label { Text("Recent Listening") } icon: { Image(systemName: "clock.arrow.circlepath").foregroundStyle(.tint) }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// The last sessions, newest first.
struct RecentSessions: View {
    let sessions: [ListeningStats.Recent]
    var title = "Recent Sessions"

    var body: some View {
        List(sessions) { session in
            LabeledContent {
                Text(DurationText.length(session.timeListening))
            } label: {
                Text(session.displayTitle ?? "Untitled")
                if let date = session.date { Text(CalendarDay(key: date)?.fullText ?? date) }
            }
        }
        .navigationTitle(title)
        .inlineTitle()
    }
}

// MARK: Shared with the month

/// A cover as wide as the place it is given.
struct SquareCover: View {
    let bookID: String
    let client: ABSClient

    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit).overlay {
            GeometryReader { CoverView(bookID: bookID, client: client, size: $0.size.width) }
        }
    }
}

/// A grouped card, as Apple's own summary screens have.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// What a part of the page shows, with a word on it at the other end.
struct SectionTitle<Detail: View>: View {
    let text: String
    @ViewBuilder let detail: Detail

    var body: some View {
        let title = Text(text).font(.title2.bold()).accessibilityAddTraits(.isHeader), detail = detail.font(.subheadline)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                title
                Spacer(minLength: 0)
                detail
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                detail
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 10)
        .padding(.bottom, -4)
    }
}

extension SectionTitle where Detail == Text? {
    init(_ text: String, detail: String? = nil, spoken: String? = nil) {
        self.init(text: text) { detail.map { Text($0).foregroundStyle(.secondary).accessibilityLabel(spoken ?? $0) } }
    }
}

/// Nothing to show: why, and what to do about it.
struct CantLoad: View {
    let title: String
    let error: ABSError
    let retry: () async -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "wifi.exclamationmark")
        } description: {
            Text((app.signInNeeded ? .signedOut : error).message)
        } actions: {
            RetryButton(retry: retry).onAccent().buttonStyle(.borderedProminent)
        }
    }
}

/// What is on the screen is from before: the latest could not be had.
struct StatsNotice: View {
    let error: ABSError
    let retry: () async -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label((app.signInNeeded ? .signedOut : error).message,
                      systemImage: app.signInNeeded ? "person.crop.circle.badge.exclamationmark" : "wifi.exclamationmark")
                    .font(.subheadline)
                RetryButton(retry: retry).buttonStyle(.borderless)
            }
        }
    }
}

struct RetryButton: View {
    let retry: () async -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.signInNeeded {
            Button("Sign In") { app.isAskingToSignIn = true }
        } else {
            Button("Try Again") { Task { await retry() } }
        }
    }
}

extension MonthTotal {
    /// "December, 18 hours, 4 minutes on 16 days"
    var spoken: String {
        seconds > 0 ? "\(month.name), \(DurationText.spoken(seconds)) on \(count(daysHeard, "day"))" : "\(month.name), no listening"
    }
}

extension CalendarMonth {
    var name: String { first.date.formatted(.gregorian.month(.wide)) }
    var shortName: String { first.date.formatted(.gregorian.month(.abbreviated)) }
}

/// Days in words. They say the year only when it isn't this one.
extension CalendarDay {
    /// "Dec 5"
    func shortText(near today: CalendarDay) -> String {
        date.formatted(year == today.year ? .gregorian.month(.abbreviated).day() : .gregorian.month(.abbreviated).day().year())
    }

    /// "January 6"
    func longText(near today: CalendarDay) -> String {
        date.formatted(year == today.year ? .gregorian.month(.wide).day() : .gregorian.month(.wide).day().year())
    }

    /// "December 30", "Nov 2": where the year is said already.
    var wordsInYear: String { date.formatted(.gregorian.month(.wide).day()) }
    var shortInYear: String { date.formatted(.gregorian.month(.abbreviated).day()) }
    /// "July 3, 2026"
    var wordsWithYear: String { date.formatted(.gregorian.month(.wide).day().year()) }
    /// "July 2026"
    var monthText: String { date.formatted(.gregorian.month(.wide).year()) }
    /// "Wednesday, December 23"
    var fullText: String { date.formatted(.gregorian.weekday(.wide).month(.wide).day()) }
    /// "Wed"
    var weekdayText: String { date.formatted(.gregorian.weekday(.abbreviated)) }
}

private extension FormatStyle where Self == Date.FormatStyle {
    /// The server's calendar, whatever the phone is set to.
    static var gregorian: Date.FormatStyle { Date.FormatStyle(calendar: CalendarMonth.calendar, timeZone: .gmt) }
}

extension Color {
    #if os(macOS)
    static let page = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    #else
    static let page = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    #endif
}
