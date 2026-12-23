import SwiftUI
import UnfoldKit

/// A month as a calendar: each day wears the cover heard most, and the line under it grows with the
/// time. The arrows step through the months.
struct MonthView: View {
    let client: ABSClient
    @State private var model: MonthModel

    init(month: CalendarMonth, summary: ListeningSummary, covers: MonthCovers, client: ABSClient) {
        self.client = client
        _model = State(initialValue: MonthModel(month: month, summary: summary, source: covers))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let error = model.error { StatsNotice(error: error) { await model.load() } }
                Card {
                    VStack(alignment: .leading, spacing: 16) {
                        heading
                        MonthCalendar(model: model, client: client)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color.page)
        .navigationTitle("Listening")
        .inlineTitle()
        .task(id: model.month.month) { await model.load() }
        .refreshable { await model.load() }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(name).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.5)
                Spacer()
                if model.isLoading { ProgressView().controlSize(.small).padding(.trailing, 4) }
                stepper("Previous Month", symbol: "chevron.backward", by: -1)
                stepper("Next Month", symbol: "chevron.forward", by: 1)
            }
            VStack(alignment: .leading, spacing: 2) {
                BigTime(seconds: model.month.seconds)
                Text(model.month.seconds > 0 ? "on \(count(model.month.daysHeard, "day"))" : "No listening")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.month.spoken)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: model.step(by: 1)
                case .decrement: model.step(by: -1)
                @unknown default: break
                }
            }
        }
    }

    private func stepper(_ name: String, symbol: String, by months: Int) -> some View {
        Button { model.step(by: months) } label: {
            Label(name, systemImage: symbol).labelStyle(.iconOnly).font(.title3.weight(.semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.borderless)
        .disabled(!model.canStep(by: months))
    }

    /// "December", or "December 2025" in another year.
    private var name: String {
        let month = model.month.month
        return month.year == model.today.year ? month.name : "\(month.name) \(String(month.year))"
    }
}

private struct MonthCalendar: View {
    let model: MonthModel
    let client: ABSClient
    private let firstWeekday = Calendar.current.firstWeekday

    var body: some View {
        let most = max(model.month.days.map(\.seconds).max() ?? 0, 1)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 7), spacing: 8) {
            ForEach(0..<7, id: \.self) { place in
                Text(weekday(place)).font(.caption.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            ForEach(0..<model.month.month.blanks(firstWeekday: firstWeekday), id: \.self) { place in
                Color.clear.frame(height: 1).id("blank \(place)").accessibilityHidden(true)
            }
            ForEach(model.month.days) { day in
                cell(day, share: day.seconds / most)
            }
        }
        // The days keep their places at any size; only the numbers stop growing.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func cell(_ day: DayTotal, share: Double) -> some View {
        let isToday = day.day == model.today, isAhead = day.day > model.today
        return VStack(spacing: 4) {
            picture(day, isAhead: isAhead)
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(day))
        .accessibilityHidden(isAhead)
    }

    @ViewBuilder private func picture(_ day: DayTotal, isAhead: Bool) -> some View {
        let square = RoundedRectangle(cornerRadius: 6)
        if let cover = model.covers[day.day] {
            SquareCover(bookID: cover.id, client: client)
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
        let cover = model.covers[day.day]
        return [day.day.fullText, DurationText.spoken(day.seconds), cover.map { $0.isPodcast ? "\($0.title), podcast" : $0.title }]
            .compactMap { $0 }.joined(separator: ", ")
    }
}
