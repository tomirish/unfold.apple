import Charts
import SwiftUI
import UnfoldKit

/// The signed-in person's listening: all time, the last 30 days, days in a row, the year day by day,
/// what was heard most and the books finished. All of it is the server's record, from every device.
struct StatsView: View {
    let client: ABSClient
    let library: LibraryModel
    /// Whether its tab is the one shown: opened again, the bars play again.
    let isOpen: Bool
    @State private var model: StatsModel
    @State private var turn = SoundWaveTurn()
    @State private var isWide = false
    @Environment(\.dynamicTypeSize) private var type

    init(client: ABSClient, library: LibraryModel, model: StatsModel? = nil, isOpen: Bool = true) {
        self.client = client
        self.library = library
        self.isOpen = isOpen
        _model = State(initialValue: model ?? StatsModel(api: client))
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 14) {
                    if let summary = model.summary, !summary.isEmpty, !summary.isUnreadable {
                        if let error = model.error { StatsNotice(error: error) { await model.load() } }
                        pieces(summary, reader: reader)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
                .frame(maxWidth: 1000)
                // Full width with nothing in it too: the messages over it are as wide as it is.
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.page)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 660 } action: { isWide = $0 }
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
        .navigationTitle("Listening")
        .inlineTitle()
        .task { await model.open() }
        .refreshable {
            await model.load()
            if model.error == nil { turn.play() }
        }
        .onChange(of: isOpen) { if isOpen { turn.play() } }
    }

    @ViewBuilder private func pieces(_ summary: ListeningSummary, reader: ScrollViewProxy) -> some View {
        let isWide = isWide && !type.isAccessibilitySize
        // Side by side only what is about as tall: a list there leaves the other half empty for screens.
        if isWide, summary.showsYear {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 14) { numbers(summary) }
                VStack(spacing: 14) { year(summary) }
            }
            // The year's rows share the height of the numbers, so both end level.
            .fixedSize(horizontal: false, vertical: true)
        } else {
            numbers(summary)
            year(summary)
        }
        MostListened(items: summary.top, client: client, columns: isWide ? 2 : 1)
        YearInReview(summary: summary, client: client, library: library, reader: reader)
        if !summary.recentSessions.isEmpty {
            NavigationLink { RecentSessions(sessions: summary.recentSessions) } label: {
                Card {
                    HStack {
                        Text("Recent Sessions")
                        Spacer()
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func numbers(_ summary: ListeningSummary) -> some View {
        AllTime(summary: summary, turn: turn)
        Tiles(tiles: [summary.todaySeconds.map { Tile(time: $0, name: "Today") },
                      summary.week.map { Tile(time: $0, name: "This Week") },
                      summary.month.map { Tile(time: $0, name: "This Month") }].compactMap { $0 })
        if let streak = summary.streak {
            Tiles(tiles: [Tile(value: count(streak, "day"), name: "In a Row")]
                + [summary.best.map { Tile(value: count($0.days, "day"), name: "Best, ended \($0.end.shortText(near: summary.today))") }].compactMap { $0 })
        }
    }

    @ViewBuilder private func year(_ summary: ListeningSummary) -> some View {
        if summary.showsYear {
            if type.isAccessibilitySize {
                YearByMonth(summary: summary, page: monthPage(summary))
            } else {
                YearByDay(summary: summary, page: monthPage(summary))
            }
        }
    }

    private func monthPage(_ summary: ListeningSummary) -> (CalendarMonth) -> MonthView {
        { MonthView(month: $0, summary: summary, covers: model.covers, client: client) }
    }
}

func count(_ number: Int, _ thing: String) -> String { number == 1 ? "1 \(thing)" : "\(number) \(thing)s" }

// MARK: The pieces

/// The total, and a bar for each of the last 30 days.
private struct AllTime: View {
    let summary: ListeningSummary
    let turn: SoundWaveTurn

    var body: some View {
        if summary.total != nil || !summary.recentDays.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    if let total = summary.total {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("All Time").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            BigTime(seconds: total)
                            if let since = summary.since {
                                Text("since \(since.longText(near: summary.today))").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("All time, \(DurationText.spoken(total))"
                            + (summary.since.map { ", since \($0.longText(near: summary.today))" } ?? ""))
                    }
                    if !summary.recentDays.isEmpty { DayBars(summary: summary, turn: turn) }
                }
            }
        }
    }
}

/// "225 h 43 min", large. Hours alone when the text is too large for both.
struct BigTime: View {
    let seconds: Double
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 48

    var body: some View {
        let (hours, minutes) = DurationText.parts(seconds)
        ViewThatFits(in: .horizontal) {
            if hours > 0 {
                Text("\(big(hours))\(unit(" h "))\(big(minutes))\(unit(" min"))").lineLimit(1)
                Text("\(big(hours))\(unit(" h"))").lineLimit(1)
            } else {
                Text("\(big(minutes))\(unit(" min"))").lineLimit(1)
            }
        }
    }

    private func big(_ number: Int) -> Text { Text(verbatim: "\(number)").font(.system(size: size, weight: .bold)) }
    private func unit(_ name: String) -> Text { Text(name).font(.title2.weight(.semibold)).foregroundStyle(.secondary) }
}

/// They start as a sound wave, the one of the app's icon, and settle into the days.
private struct DayBars: View {
    let summary: ListeningSummary
    let turn: SoundWaveTurn
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let most = max(summary.busiest?.seconds ?? 0, 1)
        VStack(spacing: 6) {
            TimelineView(.animation(paused: turn.isStill || reduceMotion)) { moment in
                chart(at: turn.isStill || reduceMotion ? SoundWave.length : turn.time(at: moment.date), most: most)
            }
            .task(id: turn.number) { await turn.run(moves: !reduceMotion) }
            if !summary.isNew { caption.font(.caption).foregroundStyle(.secondary).accessibilityHidden(true) }
        }
    }

    private func chart(at time: TimeInterval, most: Double) -> some View {
        let days = summary.recentDays
        let wave = SoundWave(heights: days.map { max($0.seconds, most / 60) / most })
        return Chart(Array(days.enumerated()), id: \.element.id) { index, day in
            let bar = wave.bar(index, at: time)
            let corner: Double = summary.isNew ? 4 : 2
            BarMark(x: .value("Day", day.day.key), yStart: .value("Time", bar.bottom), yEnd: .value("Time", bar.top),
                    width: .ratio(summary.isNew ? 0.8 : 0.7))
                // A day without listening is one of the wave until it is as low as it gets.
                .foregroundStyle(day.seconds > 0 || bar.wave > 0.02 ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                .clipShape(RoundedRectangle(cornerRadius: corner + (Self.round - corner) * bar.wave))
                .accessibilityLabel(day.day.fullText)
                .accessibilityValue(day.seconds > 0 ? DurationText.spoken(day.seconds) : "no listening")
        }
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...1)
        .chartXAxis {
            if summary.isNew {
                AxisMarks { value in
                    AxisValueLabel(value.as(String.self).flatMap(CalendarDay.init(key:))?.weekdayText ?? "", centered: true)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(height: 110)
        .accessibilityLabel(spoken)
    }

    /// More than half of any bar's width: its ends are round.
    private static let round: Double = 24

    private var most: String? {
        summary.busiest.map { "Most: \(DurationText.length($0.seconds)), \($0.day.shortText(near: summary.today))" }
    }

    @ViewBuilder private var caption: some View {
        if type.isAccessibilitySize {
            Text(most ?? "No listening in the last 30 days").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack {
                Text(summary.recentDays.first?.day.shortText(near: summary.today) ?? "")
                Spacer()
                Text(most ?? "No listening")
                Spacer()
                Text("Today")
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }

    private var spoken: String {
        let most = summary.busiest.map { "Most, \(DurationText.spoken($0.seconds)), \($0.day.longText(near: summary.today))." } ?? "No listening."
        return "Last \(summary.recentDays.count) days. \(most)"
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

    /// A long time, in whole hours once there is one.
    init(hours time: Double, name: String) {
        if time < 3600 {
            self.init(time: time, name: name)
        } else {
            self.init(value: "\(Int(time / 3600)) h", spoken: count(Int(time / 3600), "hour"), name: name)
        }
    }
}

struct Tiles: View {
    let tiles: [Tile]

    var body: some View {
        if !tiles.isEmpty { Card { TileRow(tiles: tiles) } }
    }
}

/// Figures side by side, or one under another when the text is large.
struct TileRow: View {
    let tiles: [Tile]
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            ForEach(Array(tiles.enumerated()), id: \.offset) { index, tile in
                if index > 0 { Divider() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(tile.value).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(tile.name).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(tile.name), \(tile.spoken)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A row for each month and a square for each day: the stronger the colour, the longer the listening.
private struct YearByDay: View {
    let summary: ListeningSummary
    let page: (CalendarMonth) -> MonthView
    @ScaledMetric(relativeTo: .caption) private var nameWidth: CGFloat = 30
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 22

    var body: some View {
        SectionTitle("\(String(summary.year.year)), Day by Day")
        Card {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: nameWidth)
                        DaySquares.Ticks()
                    }
                    .frame(height: 16)
                    .accessibilityHidden(true)
                    ForEach(summary.year.months) { month in
                        row(month)
                    }
                }
                key
            }
            .font(.caption)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    /// Opens the month. Rows are taller than their squares, to give a finger something to hit.
    private func row(_ month: MonthTotal) -> some View {
        NavigationLink { page(month.month) } label: { squares(month) }
            .buttonStyle(.plain)
            .disabled(month.month > summary.today.month)
            .accessibilityLabel(month.spoken)
            .accessibilityHidden(month.month > summary.today.month)
    }

    private func squares(_ month: MonthTotal) -> some View {
        HStack(spacing: 0) {
            Text(month.month.shortName).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: nameWidth, alignment: .leading)
            DaySquares(month: month, today: summary.today, steps: summary.steps)
        }
        .frame(minHeight: rowHeight, idealHeight: rowHeight, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var key: some View {
        let names = Array(summary.steps.key.enumerated())
        func item(_ step: Int, _ name: String) -> some View {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3).fill(.tint).opacity(DaySquares.strength(step + 1, of: summary.steps.count))
                    .frame(width: 11, height: 11)
                Text(name).foregroundStyle(.secondary).fixedSize()
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(names, id: \.offset) { step, name in
                    if step > 0 { Spacer(minLength: 8) }
                    item(step, name)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                ForEach([0, 2], id: \.self) { start in
                    GridRow { ForEach(names.dropFirst(start).prefix(2), id: \.offset) { item($0, $1) } }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// One month's days as 31 places in a line, so the days line up down the year.
struct DaySquares: View {
    let month: MonthTotal
    let today: CalendarDay
    let steps: TimeSteps

    private static let gap: CGFloat = 2

    static func strength(_ level: Int, of count: Int) -> Double {
        count < 2 ? 1 : 0.34 + 0.66 * Double(level - 1) / Double(count - 1)
    }

    private static func frame(_ day: Int, in size: CGSize) -> CGRect {
        let side = (size.width - 30 * gap) / 31
        let height = min(side, size.height)
        return CGRect(x: CGFloat(day - 1) * (side + gap), y: (size.height - height) / 2, width: side, height: height)
    }

    var body: some View {
        Canvas { context, size in
            for day in month.days {
                let box = Path(roundedRect: Self.frame(day.day.day, in: size), cornerRadius: 2.5)
                let level = steps.level(day.seconds)
                if day.day > today {
                    context.stroke(box, with: .style(.quaternary), lineWidth: 0.5)
                } else if level == 0 {
                    context.fill(box, with: .style(.quaternary.opacity(0.6)))
                } else {
                    var strong = context
                    strong.opacity = Self.strength(level, of: steps.count)
                    strong.fill(box, with: .style(.tint))
                }
            }
        }
    }

    /// The day numbers above the squares.
    struct Ticks: View {
        var body: some View {
            GeometryReader { geometry in
                ForEach([1, 10, 20, 31], id: \.self) { day in
                    let box = DaySquares.frame(day, in: geometry.size)
                    Text("\(day)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                        .position(x: min(box.midX, geometry.size.width - 6), y: geometry.size.height / 2)
                }
            }
        }
    }
}

/// The year for the largest text: a bar for each month, newest first.
private struct YearByMonth: View {
    let summary: ListeningSummary
    let page: (CalendarMonth) -> MonthView

    var body: some View {
        let months = summary.year.months.filter { $0.month <= summary.today.month }
        let most = max(months.map(\.seconds).max() ?? 0, 1)
        SectionTitle("\(String(summary.year.year)) by Month")
        Card {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(months.reversed()) { month in
                    NavigationLink { page(month.month) } label: { row(month, most: most) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(month.spoken)
                }
            }
        }
    }

    private func row(_ month: MonthTotal, most: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(month.month.name)
            Text(DurationText.short(month.seconds)).font(.subheadline).foregroundStyle(.secondary)
            GeometryReader { geometry in
                Capsule().fill(.tint).frame(width: geometry.size.width * month.seconds / most)
            }
            .frame(height: 8)
        }
        .contentShape(Rectangle())
    }
}

/// The five heard most, with their covers. A podcast says that it is one.
private struct MostListened: View {
    let items: [ListenedItem]
    let client: ABSClient
    let columns: Int
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if let most = items.first?.seconds {
            SectionTitle("Most Listened")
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
        let bar = Capsule().fill(.tint).frame(width: max(6, 130 * share), height: 7)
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
                             share == 1 ? "most listened" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// The year's hours, and a wall of the books finished in it: two rows, and the rest when asked for. Not
/// there until one is.
private struct YearInReview: View {
    let summary: ListeningSummary
    let client: ABSClient
    let library: LibraryModel
    let reader: ScrollViewProxy
    /// A phone's, until the first layout tells.
    @State private var width: CGFloat = 320
    @State private var showsAll = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if let finished = summary.finished, !finished.isEmpty {
            let row = CoverWall.perRow(in: width, atLeast: type.isAccessibilitySize ? 120 : 68)
            let shown = CoverWall.shown(of: finished.count, perRow: row, all: showsAll)
            SectionTitle("\(String(summary.year.year)) in Review").id(Self.top)
            Card {
                VStack(alignment: .leading, spacing: 16) {
                    TileRow(tiles: (summary.year.seconds > 0 ? [listened] : []) + [Tile(value: count(finished.count, "book"), name: "Finished")])
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: CoverWall.gap, alignment: .top), count: row), spacing: 14) {
                        ForEach(finished.prefix(shown)) { book in
                            VStack(spacing: 5) {
                                SquareCover(bookID: book.id, client: client)
                                Text(summary.day(of: book).shortText(near: summary.today)).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(title(book)), finished \(summary.day(of: book).longText(near: summary.today))")
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    if finished.count > CoverWall.shown(of: finished.count, perRow: row, all: false) {
                        Button { showsAll.toggle() } label: {
                            Text(showsAll ? "Show Less" : "Show All \(finished.count)")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        // Shorter than where it was scrolled to: back to the review, not past the end. Only once
                        // it is shorter: a jump in the same step has no effect.
                        .onChange(of: showsAll) { if !showsAll { reader.scrollTo(Self.top, anchor: .top) } }
                    }
                }
            }
        }
    }

    private static let top = "year in review"

    private var listened: Tile {
        Tile(hours: summary.year.seconds, name: "Listened")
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

    /// Two rows until all are asked for.
    static func shown(of count: Int, perRow: Int, all: Bool) -> Int { all ? count : min(count, 2 * perRow) }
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

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, -6)
            .accessibilityAddTraits(.isHeader)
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

private struct RetryButton: View {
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
