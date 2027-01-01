import SwiftUI
import UnfoldKit

/// The book that was tapped, for its days.
@MainActor @Observable final class PickedBook {
    var book: DayBook?
    init(_ book: DayBook? = nil) { self.book = book }
}

/// The person's listening in a week, a month, a year or all of it: one switch, and the whole page follows. The time
/// stands as bars on an open book, with the books of a week or a month under it and a few figures or facts. A tap on one of
/// those books shows the days it was heard, however long ago. All of it is the server's record, from every device.
struct StatsView: View {
    let client: ABSClient
    let library: LibraryModel
    let model: StatsModel
    /// Opens a book's page on top of this one.
    let open: (String) -> Void
    @State private var opening: BookOpening
    @State private var turn: SoundWaveTurn
    /// What the bars showed before.
    @State private var leaving: RangeTotal?
    /// How many weeks, months or years before the present one is shown.
    @State private var back = 0
    /// The day that was tapped, for its books.
    @State private var selected: CalendarDay?
    @State private var picked: PickedBook
    @State private var scroll = ScrollPosition(edge: .top)
    /// Until a finger moves the page.
    @State private var goesUp = false
    @State private var recap: ListeningRecap?
    @State private var place = HalfPlace()
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(client: ABSClient, library: LibraryModel, model: StatsModel, opening: BookOpening = BookOpening(), turn: SoundWaveTurn = SoundWaveTurn(), picked: PickedBook = PickedBook(),
         open: @escaping (String) -> Void) {
        self.client = client
        self.library = library
        self.model = model
        self.open = open
        _opening = State(initialValue: opening)
        _turn = State(initialValue: turn)
        _picked = State(initialValue: picked)
    }

    private var book: DayBook? { picked.book }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let summary = model.summary, !summary.isEmpty, !summary.isUnreadable {
                    if let error = model.error { StatsNotice(error: error) { await model.load() } }
                    pieces(summary)
                }
            }
            // As wide as the page offers, and never as wide as what is in it: the book has the width measured
            // here, and a page that got narrower would stay as wide as its old book.
            .frame(minWidth: 0, maxWidth: .infinity)
            .onGeometryChange(for: CGRect.self) { CGRect(x: $0.frame(in: .global).minX, y: 0, width: $0.size.width, height: 0) } action: { place = HalfPlace($0) }
            .padding(.horizontal)
            .padding(.bottom, 24)
            .frame(maxWidth: 1000)
            // Full width with nothing in it too: the messages over it are as wide as it is.
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($scroll)
        // Far down the page its days would be out of sight.
        .onChange(of: book?.id) { goUp() }
        // A Duo's bar went away on the way down. It comes back over the top the page has just gone to, which is higher then.
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, _ in if goesUp { goUp() } }
        .onScrollPhaseChange { _, phase in if phase == .interacting { goesUp = false } }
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
                CantLoad(title: "Can't Load Your Listening", error: error) { await model.load() }
            } else {
                ProgressView("Loading your listening")
            }
        }
        .navigationTitle("Listening Stats")
        .inlineTitle()
        .task { await model.open() }
        .refreshable { await model.load() }
        .task(id: Asked(months: monthsToAskFor, source: ObjectIdentifier(model.dayBooks))) {
            let months = monthsToAskFor
            // The month passed on the way to another one is not asked for: each answer costs the server a lot.
            guard !months.isEmpty, (try? await Task.sleep(for: .milliseconds(back == 0 ? 0 : 400))) != nil else { return }
            for month in months where !Task.isCancelled { await model.dayBooks.load(month) }
        }
        .task(id: AskedBook(id: book?.id, source: ObjectIdentifier(model.dayBooks))) {
            guard let book else { return }
            await load(book)
        }
        // The server told anew: the days of the book are asked for again.
        .onChange(of: ObjectIdentifier(model.dayBooks)) { if book != nil { turn.play(waits: true) } }
        .follows(library, model, in: $recap)
    }

    @ViewBuilder private func pieces(_ summary: ListeningSummary) -> some View {
        let isLarge = type.isAccessibilitySize, isWide = place.hasRoomForTwo && !isLarge
        if let range = summary.total(of: model.range, back: back) {
            if isWide {
                HStack(alignment: .top, spacing: 0) {
                    heading(summary, range).frame(width: place.crease, alignment: .leading)
                    rangeSwitch.padding(.leading, 18)
                }
            } else {
                rangeSwitch
                heading(summary, range)
            }
            chart(summary, range)
            if range.range == .year || range.range == .all {
                let isEver = range.range == .all
                if let facts = isEver ? recap?.ever : recap?.years[range.first.year] {
                    FactGrid(facts: Fact.all(facts, today: summary.today, isEver: isEver), perRow: isLarge ? 1 : isWide ? 4 : 2, client: client)
                }
            } else if isWide {
                // The figures are the range's, and go with it when a book is tapped.
                HStack(alignment: .top, spacing: 24) {
                    VStack(spacing: 14) { books(range, perRow: 4) }.frame(width: place.crease - 12)
                    VStack(spacing: 14) {
                        dayDetail(summary, range)
                        if book == nil { Figures(rows: range.figures(summary), isInARow: true) }
                    }
                    // Empty too: the books stay where they are.
                    .frame(maxWidth: .infinity)
                }
            } else {
                if !isLarge { dayDetail(summary, range) }
                books(range, perRow: isLarge ? 2 : 4)
                if book == nil { Figures(rows: range.figures(summary), isInARow: !isLarge) }
            }
        } else {
            Figures(rows: [summary.todaySeconds.map { Tile(length: $0, name: "Today") }, summary.total.map { Tile(length: $0, name: "All Time") }].compactMap(\.self),
                    isInARow: false)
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

    // MARK: The bars

    @ViewBuilder private func chart(_ summary: ListeningSummary, _ range: RangeTotal) -> some View {
        let total = shown(summary) ?? range, isWaiting = isWaiting
        if type.isAccessibilitySize {
            if isWaiting {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                BarList(total: total, selected: selected, tap: book == nil ? { tap($0, in: summary) } : nil) { detail($0, summary, range) }
            }
        } else {
            StatsBookView(title: range.title(summary), total: total, leaving: leaving, isWaiting: isWaiting, opening: opening, turn: turn, place: place,
                          selected: selected, tap: book == nil ? { tap($0, in: summary) } : nil)
                #if os(iOS)
                .gesture(RangeSwipe { step($0 ? 1 : -1, in: summary) != nil } ended: { go(to: back + ($0 ? 1 : -1), in: summary) })
                #endif
        }
    }

    /// Of the book, or else of the range. While the book's days are on their way it is still the range, all wave.
    private func shown(_ summary: ListeningSummary) -> RangeTotal? {
        let range = summary.total(of: model.range, back: back)
        guard let book, !isWaiting else { return range }
        return summary.total(of: model.dayBooks.days(ofBook: book.id) ?? BookDays(days: [:], isWhole: false), most: place.hasRoomForTwo ? 16 : 10)
    }

    private var isWaiting: Bool { book.map { model.dayBooks.days(ofBook: $0.id) == nil && model.dayBooks.error(ofBook: $0.id) == nil } ?? false }

    /// Goes to another picture: the bars get there through the wave.
    private func change(_ next: () -> Void) {
        leaving = model.summary.flatMap(shown)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) {
            selected = nil
            next()
        }
        // One that failed before is asked for again.
        turn.play(waits: book.map { model.dayBooks.days(ofBook: $0.id) == nil } ?? false)
    }

    // MARK: A range and the ones before it

    private func heading(_ summary: ListeningSummary, _ range: RangeTotal) -> some View {
        Group {
            if let book {
                let days = model.dayBooks.days(ofBook: book.id)
                BookHeading(book: book, total: isWaiting ? nil : shown(summary), isWhole: days?.isWhole != false, today: summary.today,
                            error: model.dayBooks.error(ofBook: book.id), open: book.isPodcast || !library.mayHave(book) ? nil : { open(book.id) }) {
                    turn.play(waits: true)
                    await load(book)
                }
            } else {
                RangeHeading(summary: summary, total: range, back: back, hasEarlier: step(1, in: summary) != nil, hasLater: step(-1, in: summary) != nil) { go(to: $0, in: summary) }
            }
        }
    }

    /// The week, month or year with the last day on show: the present one stays the present one, and an old year
    /// goes on to its own December.
    private func pick(_ range: StatsRange) {
        guard range != model.range, let summary = model.summary, let total = summary.total(of: model.range, back: back) else { return }
        show(range, with: min(total.last, summary.today), in: summary)
    }

    private func show(_ range: StatsRange, with day: CalendarDay, in summary: ListeningSummary) {
        change {
            picked.book = nil
            back = summary.back(to: day, in: range)
            model.pick(range)
        }
    }

    /// The one before this one, or after it with -1. Nil when there is none, or a book has their place.
    private func step(_ step: Int, in summary: ListeningSummary) -> RangeTotal? {
        guard book == nil, model.range != .all, step > 0 ? summary.hasEarlier(than: back, in: model.range) : back > 0 else { return nil }
        return summary.total(of: model.range, back: back + step)
    }

    private func go(to back: Int, in summary: ListeningSummary) {
        guard back != self.back else { return }
        change { self.back = back }
    }

    // MARK: A day and its books

    private struct Asked: Equatable {
        let months: [CalendarMonth]
        let source: ObjectIdentifier
    }

    /// Of the week or the month. A longer time has no books.
    private var monthsToAskFor: [CalendarMonth] {
        guard model.range == .week || model.range == .month, let range = model.summary?.total(of: model.range, back: back), range.seconds > 0 else { return [] }
        return DayBooks.months(from: range.first, to: range.last)
    }

    /// A year shows itself, and so does a month. A day tells its books, until it is tapped again.
    private func tap(_ bar: RangeTotal.Bar, in summary: ListeningSummary) {
        switch summary.total(of: model.range, back: back)?.piece {
        case .year: show(.year, with: bar.first, in: summary)
        case .month: show(.month, with: bar.first, in: summary)
        case .day where bar.seconds > 0 || selected != nil:
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { selected = bar.seconds > 0 && bar.first != selected ? bar.first : nil }
        default: break
        }
    }

    @ViewBuilder private func dayDetail(_ summary: ListeningSummary, _ range: RangeTotal) -> some View {
        if let selected { Card { detail(selected, summary, range) } }
    }

    private func detail(_ day: CalendarDay, _ summary: ListeningSummary, _ range: RangeTotal) -> DayDetail {
        DayDetail(day: day, seconds: range.bars.first { $0.first == day }?.seconds ?? 0, books: model.dayBooks,
                  finished: Set((recap?.finished ?? []).filter { $0.day == day }.map(\.id)), client: client, isThere: { library.mayHave($0) }, open: open)
    }

    // MARK: The books and their days

    private struct AskedBook: Equatable {
        let id: String?
        let source: ObjectIdentifier
    }

    @ViewBuilder private func books(_ range: RangeTotal, perRow: Int) -> some View {
        if range.seconds > 0 {
            SectionTitle("Books")
            if let books = model.dayBooks.books(from: range.first, to: range.last) {
                if books.isEmpty { Text("Your server doesn't say which books.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: perRow), spacing: 14) {
                    ForEach(books) { heard in
                        HeardCover(book: heard, isSelected: heard.id == book?.id, library: library, client: client) {
                            pick(heard.id == book?.id ? nil : heard)
                        }
                    }
                }
            } else if let month = monthsToAskFor.first(where: { model.dayBooks.error(of: $0) != nil }), let error = model.dayBooks.error(of: month) {
                StatsNotice(error: error) { for month in monthsToAskFor { await model.dayBooks.load(month) } }
            } else {
                LoadingBooks()
            }
        }
    }

    private func goUp() {
        goesUp = true
        withAnimation(reduceMotion ? nil : .smooth) { scroll.scrollTo(edge: .top) }
    }

    private func pick(_ book: DayBook?) { change { picked.book = book } }

    private func load(_ book: DayBook) async {
        let source = model.dayBooks
        await source.load(book: book.id, heard: model.stats?.items?.first { $0.id == book.id }?.seconds)
        if self.book?.id == book.id, source === model.dayBooks, !isWaiting { turn.settle() }
    }
}
