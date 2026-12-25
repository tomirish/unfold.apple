import SwiftUI
import UnfoldKit

/// A month as a calendar: each day wears the cover heard most, and the line under it grows with the time.
/// Under the week of the tapped day stand its books, unless they have their place elsewhere.
struct MonthCalendar: View {
    let month: MonthTotal
    let today: CalendarDay
    let books: DayBooks
    let selected: CalendarDay?
    let client: ABSClient
    let tap: (CalendarDay) -> Void
    let detail: (CalendarDay) -> DayDetail?
    private let firstWeekday = Calendar.current.firstWeekday

    init(month: MonthTotal, today: CalendarDay, books: DayBooks, selected: CalendarDay?, client: ABSClient,
         tap: @escaping (CalendarDay) -> Void, detail: @escaping (CalendarDay) -> DayDetail?) {
        self.month = month
        self.today = today
        self.books = books
        self.selected = selected
        self.client = client
        self.tap = tap
        self.detail = detail
    }

    var body: some View {
        let most = max(month.days.map(\.seconds).max() ?? 0, 1), id = month.month
        VStack(spacing: 14) {
            if let error = books.error(of: id) { StatsNotice(error: error) { await books.load(id) } }
            Card {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { place in
                            Text(weekday(place)).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                        }
                    }
                    .accessibilityHidden(true)
                    ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                        HStack(alignment: .top, spacing: 6) {
                            ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                                if let day { cell(day, share: day.seconds / most) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                            }
                        }
                        if let selected, week.contains(where: { $0?.day == selected }), let detail = detail(selected) {
                            detail.padding(.vertical, 8)
                        }
                    }
                    if books.isLoading(id) { LoadingBooks() }
                }
                // The days keep their places at any size; only the numbers stop growing.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
    }

    /// Seven places each, empty before the 1st and after the last.
    private var weeks: [[DayTotal?]] {
        var places = Array(repeating: DayTotal?.none, count: month.month.blanks(firstWeekday: firstWeekday)) + month.days
        places += Array(repeating: nil, count: (7 - places.count % 7) % 7)
        return stride(from: 0, to: places.count, by: 7).map { Array(places[$0..<($0 + 7)]) }
    }

    private func cell(_ day: DayTotal, share: Double) -> some View {
        let isToday = day.day == today, isAhead = day.day > today
        return Button { tap(day.day) } label: {
            VStack(spacing: 4) {
                picture(day, isAhead: isAhead)
                    .overlay { if day.day == selected { RoundedRectangle(cornerRadius: 8).stroke(.tint, lineWidth: 2.5).padding(-2.5) } }
                GeometryReader { geometry in
                    if day.seconds > 0 { Capsule().fill(.tint).frame(width: geometry.size.width * max(0.12, share)) }
                }
                .frame(height: 3)
                Text("\(day.day.day)")
                    .font(.caption.weight(isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? AnyShapeStyle(Color("OnAccent")) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .background { if isToday { Capsule().fill(.tint) } }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(day.seconds == 0)
        .accessibilityLabel(spoken(day))
        .accessibilityAddTraits(day.day == selected ? .isSelected : [])
        .accessibilityHidden(isAhead)
    }

    @ViewBuilder private func picture(_ day: DayTotal, isAhead: Bool) -> some View {
        let square = RoundedRectangle(cornerRadius: 6)
        if let book = books.books(of: day.day)?.first {
            SquareCover(bookID: book.id, client: client)
        } else if isAhead {
            square.strokeBorder(.quaternary, lineWidth: 1).aspectRatio(1, contentMode: .fit)
        } else {
            square.fill(.quaternary.opacity(0.6)).aspectRatio(1, contentMode: .fit)
                .overlay { if day.seconds > 0 { Image(systemName: "headphones").font(.footnote).foregroundStyle(.secondary) } }
        }
    }

    private func weekday(_ place: Int) -> String {
        var calendar = CalendarMonth.calendar
        calendar.locale = .current
        return calendar.veryShortStandaloneWeekdaySymbols[(firstWeekday - 1 + place) % 7]
    }

    /// "Wednesday, December 23, 42 minutes, Field Notes"
    private func spoken(_ day: DayTotal) -> String {
        guard day.seconds > 0 else { return "\(day.day.fullText), no listening" }
        let book = books.books(of: day.day)?.first
        return [day.day.fullText, DurationText.spoken(day.seconds), book.map { $0.isPodcast ? "\($0.title), podcast" : $0.title }]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// One day: its time, and its books with theirs.
struct DayDetail: View {
    let day: CalendarDay
    let seconds: Double
    let books: DayBooks
    /// The ones finished on it.
    let finished: Set<String>
    let client: ABSClient
    /// Whether the server still has it, as far as is known.
    let isThere: (DayBook) -> Bool
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(day.fullText)
                    Spacer(minLength: 0)
                    Text(DurationText.length(seconds))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.fullText)
                    Text(DurationText.length(seconds))
                }
            }
            .font(.headline)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(day.fullText), \(DurationText.spoken(seconds))")
            .accessibilityAddTraits(.isHeader)
            if let heard = books.books(of: day) {
                if heard.isEmpty { Text("Your server doesn't say which book.").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(heard) { row($0) }
            } else if let error = books.error(of: day.month) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(error.message, systemImage: "wifi.exclamationmark").font(.subheadline)
                    RetryButton { await books.load(day.month) }.buttonStyle(.borderless)
                }
            } else {
                LoadingBooks()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ book: DayBook) -> some View {
        // A podcast has no page in Unfold.
        if book.isPodcast || !isThere(book) {
            label(book, opens: false)
        } else {
            Button { open(book.id) } label: { label(book, opens: true).contentShape(.rect) }
                .buttonStyle(.plain)
        }
    }

    private func label(_ book: DayBook, opens: Bool) -> some View {
        let times = times(of: book)
        return HStack(spacing: 12) {
            SquareCover(bookID: book.id, client: client).frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).lineLimit(2)
                if !times.isEmpty { Text(times.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary) }
                if finished.contains(book.id) { Text("Finished").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            Text(DurationText.length(book.seconds)).font(.subheadline).foregroundStyle(.secondary).fixedSize()
            if opens { Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.tertiary) }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([book.title] + (book.isPodcast ? ["podcast"] : []) + [DurationText.spoken(book.seconds)] + times + (finished.contains(book.id) ? ["finished"] : []))
            .joined(separator: ", "))
    }
}

private extension DayDetail {
    /// "7:10 AM to 8:05 AM", a line for each sitting up to three.
    func times(of book: DayBook) -> [String] {
        let shown = book.sittings.prefix(3).map { $0.text(on: day, timeZone: .current) }, more = book.sittings.count - shown.count
        return more > 0 ? shown + ["and \(more) more"] : shown
    }
}

/// While the server looks: far back it can take a while.
private struct LoadingBooks: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Asking your server for the books").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 24)
        .accessibilityElement(children: .combine)
    }
}
