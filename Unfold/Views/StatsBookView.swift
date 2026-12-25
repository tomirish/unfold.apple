import SwiftUI
import UnfoldKit

/// Where the book lies: its width, and the crease of its pages on an open Duo's fold.
struct BookPlace: Equatable {
    /// A phone's, until the first layout tells.
    var width: CGFloat = 370
    var crease: CGFloat = 185

    init() {}

    /// From the book's own place in the window. In hundredths of a point: a page laid out for this width comes
    /// out wider by the last digit of a sum, and measured to that digit it would be laid out anew for ever.
    @MainActor init(_ frame: CGRect) {
        width = (frame.width * 100 + 0.001).rounded(.down) / 100
        crease = YearBook.crease(left: (frame.minX * 100).rounded() / 100, width: width, screen: Self.screenWidth ?? width)
    }

    /// The fold is the screen's, not the window's. The Mac has none.
    @MainActor private static var screenWidth: CGFloat? {
        #if os(macOS)
        nil
        #else
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen.bounds.width }.first
        #endif
    }
}

/// A page on its way over, and what lies on both sides of it.
struct BookLeaf {
    let earlier: RangeTotal
    let later: RangeTotal
}

/// The range as an open book: its bars stand on the two pages, and a year has its days under them, the
/// stronger a day's color, the longer the listening. A tap on a bar tells which one, and one on a month shows it.
/// A finger held on the bars reads them, one after the other as it goes.
struct StatsBookView: View {
    let summary: ListeningSummary
    let total: RangeTotal
    /// The range before this one: its bars make room for the wave.
    let leaving: RangeTotal?
    let opening: BookOpening
    let turn: SoundWaveTurn
    /// Shown while its page turns.
    let leaf: BookLeaf?
    let pageTurn: PageTurn
    let place: BookPlace
    /// The day that was tapped: the others stand back.
    let selected: CalendarDay?
    let tap: (RangeTotal.Bar) -> Void
    /// The bar under a finger that is held.
    @State private var touched: CalendarDay?
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @ScaledMetric(relativeTo: .caption) private var scaledName: CGFloat = 20

    /// What shows under a page: the pages below it.
    private static let edge: CGFloat = 5
    private var moves: Bool { !reduceMotion && !hasVoiceOver }
    private var name: CGFloat { min(scaledName, 28) }

    var body: some View {
        let height = book(of: total).height, isStill = opening.isOpen || !moves
        VStack(spacing: 10) {
            Group {
                if let leaf, isStill, !pageTurn.isStill {
                    TimelineView(.animation(paused: !pageTurn.isTurning)) { moment in
                        turning(leaf, share: pageTurn.share(at: moment.date))
                    }
                    .allowsHitTesting(false)
                } else {
                    TimelineView(.animation(paused: isStill)) { moment in
                        pages(share: isStill ? 1 : opening.share(at: moment.date), height: height)
                    }
                }
            }
            .frame(height: height + Self.edge)
            .overlay(alignment: .topLeading) { if let bar = total.bars.first(where: { $0.first == touched }) { reading(bar) } }
            .sensoryFeedback(.selection, trigger: touched) { _, now in now != nil }
            .frame(maxWidth: .infinity)
            // The wave waits for the book: never both at once. Another range on the way there starts this anew.
            .task(id: [opening.number, turn.number]) {
                await opening.run(moves: moves)
                if opening.isOpen, !Task.isCancelled { await turn.run(moves: moves) }
            }
            .task(id: pageTurn.number) { await pageTurn.run() }
            if total.range == .year { ColorKey(steps: summary.steps).padding(.horizontal, 4) }
        }
        .font(.caption)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func book(of total: RangeTotal) -> StatsBook {
        StatsBook(width: place.width, crease: place.crease, name: name, count: total.bars.count, hasTimes: total.hasTimes, hasMonths: total.range == .year)
    }

    /// What the held finger is on: over the book, where the finger doesn't cover it, and never past its sides.
    private func reading(_ bar: RangeTotal.Bar) -> some View {
        let slot = book(of: total).slot(total.bars.firstIndex(of: bar) ?? 0)
        return OverTheBook(middle: (slot.lowerBound + slot.upperBound) / 2) {
            VStack(spacing: 1) {
                Text(bar.fullName(total)).foregroundStyle(.secondary)
                Text(bar.seconds > 0 ? DurationText.length(bar.seconds) : "No listening").font(.subheadline.bold())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        }
        // It goes with the finger, and does not come after it.
        .transaction { $0.animation = nil }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Closed, the book lies in the middle with its cover up. The cover turns over the crease, and its back
    /// is the left page.
    private func pages(share: Double, height: CGFloat) -> some View {
        let left = place.crease, right = place.width - place.crease
        return ZStack(alignment: .topLeading) {
            paper(total, isRight: true).frame(width: right).offset(x: left)
            if share < 0.5 {
                cover.frame(width: left).modifier(Lifted(share: share, isRight: true)).offset(x: left)
            } else {
                paper(total, isRight: false).frame(width: left).modifier(Lifted(share: 1 - share, isRight: false))
            }
        }
        .frame(width: place.width, height: height + Self.edge, alignment: .topLeading)
        .offset(x: (1 - share) * (place.width - right) / -2)
    }

    /// The later left page goes over the crease, and its back is the earlier right one.
    private func turning(_ leaf: BookLeaf, share: Double) -> some View {
        let left = place.crease, right = place.width - place.crease
        return ZStack(alignment: .topLeading) {
            paper(leaf.earlier, isRight: false).frame(width: left)
            paper(leaf.later, isRight: true).frame(width: right).offset(x: left)
            if share < 0.5 {
                paper(leaf.later, isRight: false).frame(width: left).modifier(Lifted(share: share, isRight: false))
            } else {
                paper(leaf.earlier, isRight: true).frame(width: right).modifier(Lifted(share: 1 - share, isRight: true)).offset(x: left)
            }
        }
        .frame(width: place.width, alignment: .topLeading)
    }

    private func paper(_ total: RangeTotal, isRight: Bool) -> some View {
        let shape = PaperShape(isRight: isRight), book = book(of: total)
        return ZStack(alignment: .topLeading) {
            shape.fill(Color.paperEdge).padding(.top, Self.edge)
            shape.fill(Color.paper).overlay { shape.fill(shade(isRight: isRight)) }.padding(.bottom, Self.edge)
            bars(of: total, on: book, isRight: isRight)
            if let months = book.months {
                let year = summary.total(ofYear: total.first.year)
                ForEach(isRight ? 7...12 : 1...6, id: \.self) { number in
                    let place = months.place(ofMonth: number)
                    month(year.months[number - 1], months)
                        .frame(width: place.width, height: place.height, alignment: .topLeading)
                        .offset(x: place.minX - (isRight ? book.crease : 0), y: place.minY)
                }
                .transition(.opacity)
            }
        }
    }

    private func bars(of total: RangeTotal, on book: StatsBook, isRight: Bool) -> some View {
        let isStill = turn.isStill || !moves, wave = SoundWave(heights: total.heights), before = leaving.map { (book: self.book(of: $0), heights: $0.heights) }
        let all = Array(total.bars.enumerated()), own = isRight ? all[book.left...] : all[..<book.left]
        return TimelineView(.animation(paused: isStill)) { moment in
            let time = isStill ? SoundWave.length : turn.time(at: moment.date)
            Canvas { context, _ in
                if isRight { context.translateBy(x: -book.crease, y: 0) }
                let times = times(of: total, on: book, in: context)
                if let before {
                    for index in isRight ? before.book.left..<before.book.count : 0..<before.book.left where before.heights[index] > 0 {
                        guard let bar = SoundWave.leaving(before.heights[index], at: time) else { break }
                        var fading = context
                        fading.opacity = 1 - bar.wave * bar.wave
                        fading.fill(before.book.shape(from: bar.bottom, to: bar.top, roundness: bar.wave, at: index), with: .style(.tint))
                    }
                }
                for (index, day) in own {
                    draw(day, of: total, wave.bar(index, at: time), at: index, on: book, times, in: context)
                }
            }
        }
        .accessibilityChildren {
            HStack(spacing: 0) {
                ForEach(own.map(\.element).filter { !$0.isAhead }) { bar in
                    Button(bar.name(total)) { tap(bar) }
                        .accessibilityValue(bar.seconds > 0 ? DurationText.spoken(bar.seconds) : "no listening")
                        .accessibilityAddTraits(bar.first == selected ? .isSelected : [])
                }
            }
        }
        .frame(height: book.base + name + 4)
        .contentShape(Rectangle())
        .onTapGesture { finger in
            if let index = book.bar(at: finger.x + (isRight ? book.crease : 0)), !total.bars[index].isAhead { tap(total.bars[index]) }
        }
        .onHeldFinger { finger in
            // A day still to come has nothing to say: the last one before it does.
            let index = finger.flatMap { book.bar(at: $0.x + (isRight ? book.crease : 0)) }
            touched = index.flatMap { total.bars[...$0].last { !$0.isAhead } ?? total.bars.first }?.first
        }
    }

    /// The times over the bars, all of them the same size and the same way, or none.
    private struct Times {
        var isTight = false
        var scale = 1.0
    }

    private func times(of total: RangeTotal, on book: StatsBook, in context: GraphicsContext) -> Times? {
        guard total.hasTimes, let slot = total.bars.isEmpty ? nil : book.slot(book.count - 1) else { return nil }
        let room = min(slot.upperBound - slot.lowerBound, book.slot(0).upperBound - book.slot(0).lowerBound) - 2
        func scale(isTight: Bool) -> Double {
            let widest = total.bars.filter { $0.seconds > 0 }.map { width(of: Text($0.time(total, isTight: isTight)), in: context) }.max() ?? 0
            return widest > room ? room / widest : 1
        }
        if scale(isTight: false) == 1 { return Times() }
        let tight = scale(isTight: true)
        return tight < 0.6 ? nil : Times(isTight: true, scale: tight)
    }

    private func width(of words: Text, in context: GraphicsContext) -> Double {
        context.resolve(words).measure(in: CGSize(width: 400, height: 100)).width
    }

    /// A bar with its words. One without listening is one of the wave until it is as low as it gets.
    private func draw(_ day: RangeTotal.Bar, of total: RangeTotal, _ bar: SoundWave.Bar, at index: Int, on book: StatsBook, _ times: Times?, in context: GraphicsContext) {
        let slot = book.slot(index), middle = (slot.lowerBound + slot.upperBound) / 2
        var context = context
        let lit = touched ?? selected
        if let lit, day.first != lit { context.opacity = 0.4 }
        if day.seconds > 0 || bar.wave > 0.02 {
            var own = context
            if day.seconds == 0 { own.opacity *= bar.wave }
            own.fill(book.shape(from: bar.bottom, to: bar.top, roundness: bar.wave, at: index), with: .style(.tint))
        }
        if day.seconds == 0, bar.wave < 1 {
            var dash = context
            dash.opacity *= (day.isAhead ? 0.5 : 1) * (1 - bar.wave)
            dash.fill(book.shape(from: 0, to: 0, at: index), with: .style(.tertiary))
        }
        func write(_ words: Text, scale: Double, at y: Double, _ context: GraphicsContext) {
            var own = context
            own.translateBy(x: middle, y: y)
            own.scaleBy(x: scale, y: scale)
            own.draw(words, at: .zero, anchor: .center)
        }
        if let label = day.label(total) {
            let words = Text(label).fontWeight(day.isNow || day.first == lit ? .bold : .regular).foregroundStyle(day.isNow ? .primary : .secondary)
            let room = book.count > 20 ? 40 : slot.upperBound - slot.lowerBound - 1
            write(words, scale: min(1, room / width(of: words, in: context)), at: book.base + 4 + name / 2, context)
        }
        guard day.seconds > 0, bar.wave < 0.25 else { return }
        var settled = context
        settled.opacity *= 1 - bar.wave * 4
        func y(over height: Double) -> Double { book.base - height * (book.base - book.top) - name / 2 }
        if let times {
            write(Text(day.time(total, isTight: times.isTight)).foregroundStyle(.secondary), scale: times.scale, at: y(over: bar.top), settled)
        } else if day.first == selected, touched == nil {
            // Too thin for all of them, so only the picked one has its time, over the bars beside it too.
            let words = Text(day.time(total)).fontWeight(.semibold), half = width(of: words, in: context) / 2 + 2, heights = total.heights
            let beside = (0..<book.count).filter { book.slot($0).upperBound > middle - half && book.slot($0).lowerBound < middle + half }
            write(words, scale: 1, at: y(over: beside.map { heights[$0] }.max() ?? bar.top), settled)
        }
    }

    /// The page bends down to the crease, and the left one lies in more shadow.
    private func shade(isRight: Bool) -> LinearGradient {
        LinearGradient(stops: [.init(color: .paperShade.opacity(isRight ? 0.7 : 1), location: 0), .init(color: .paperShade.opacity(0), location: 0.13)],
                       startPoint: isRight ? .leading : .trailing, endPoint: isRight ? .trailing : .leading)
    }

    private var cover: some View {
        PaperShape(isRight: true).fill(accent)
            .overlay {
                Text(total.title(summary)).font(.largeTitle.bold()).multilineTextAlignment(.center).minimumScaleFactor(0.5).onAccent()
            }
            .overlay(alignment: .leading) {
                Rectangle().fill(.black.opacity(0.18)).frame(width: 2).padding(.leading, 14).padding(.vertical, YearBook.lean)
            }
            .padding(.bottom, Self.edge)
    }

    private func month(_ month: MonthTotal, _ book: YearBook) -> some View {
        let isAhead = month.month > summary.today.month
        return Button { if let bar = total.bars.first(where: { $0.first == month.month.first }) { tap(bar) } } label: {
            ZStack(alignment: .topLeading) {
                Text(month.month.shortName).fontWeight(.semibold).foregroundStyle(.secondary).lineLimit(1)
                MonthSquares(month: month, today: summary.today, steps: summary.steps, book: book)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isAhead)
        .accessibilityLabel(month.spoken)
        .accessibilityHidden(isAhead)
    }
}

private extension StatsBook {
    /// Never lower than a dash, and round at both ends while it is one of the wave.
    func shape(from low: Double, to high: Double, roundness: Double = 0, at index: Int) -> Path {
        let slot = slot(index), full = base - top, least = 3.0, corner = count > 20 ? 2.0 : 4.0
        let size = max((high - low) * full, least), bottom = min(base - low * full, base)
        let box = CGRect(x: (slot.lowerBound + slot.upperBound - barWidth) / 2, y: bottom - size, width: barWidth, height: size)
        return Path(roundedRect: box, cornerRadius: min(corner + (barWidth / 2 - corner) * roundness, size / 2, barWidth / 2))
    }
}

/// Stands on the book's upper edge, over a place on it, and never past its sides.
private struct OverTheBook: Layout {
    let middle: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for label in subviews {
            let size = label.sizeThatFits(.unspecified), last = max(bounds.width - size.width, 0)
            label.place(at: CGPoint(x: bounds.minX + min(max(middle - size.width / 2, 0), last), y: bounds.minY + 4 - size.height), proposal: ProposedViewSize(size))
        }
    }
}

/// A page held up over the crease: flat at 0, on its edge at a half.
private struct Lifted: ViewModifier {
    let share: Double
    let isRight: Bool

    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(isRight ? -180 * share : 180 * share), axis: (0, 1, 0), anchor: isRight ? .leading : .trailing, perspective: 0.3)
    }
}

/// A page seen a little from above: its outer edge stands over the crease.
private struct PaperShape: Shape {
    let isRight: Bool

    func path(in box: CGRect) -> Path {
        let outer = isRight ? box.maxX : box.minX, inner = isRight ? box.minX : box.maxX, lean = YearBook.lean
        let corners = [CGPoint(x: inner, y: box.minY + lean), CGPoint(x: outer, y: box.minY),
                       CGPoint(x: outer, y: box.maxY), CGPoint(x: inner, y: box.maxY - lean)]
        var path = Path()
        path.move(to: corners[0])
        path.addArc(tangent1End: corners[1], tangent2End: corners[2], radius: 9)
        path.addArc(tangent1End: corners[2], tangent2End: corners[3], radius: 9)
        path.addLine(to: corners[3])
        path.closeSubpath()
        return path
    }
}

/// A month's days as a small calendar.
private struct MonthSquares: View {
    let month: MonthTotal
    let today: CalendarDay
    let steps: TimeSteps
    let book: YearBook
    private let firstWeekday = Calendar.current.firstWeekday

    var body: some View {
        Canvas { context, _ in
            let blanks = month.month.blanks(firstWeekday: firstWeekday)
            for day in month.days {
                let box = Path(roundedRect: book.square(ofDay: day.day.day, blanks: blanks), cornerRadius: book.side * 0.28)
                let level = steps.level(day.seconds)
                if day.day > today {
                    context.stroke(box, with: .style(.tertiary), lineWidth: 0.5)
                } else if level == 0 {
                    context.fill(box, with: .style(.quaternary.opacity(0.6)))
                } else {
                    var strong = context
                    strong.opacity = ColorKey.strength(level, of: steps.count)
                    strong.fill(box, with: .style(.tint))
                }
            }
        }
    }
}

/// What each strength of the color stands for.
private struct ColorKey: View {
    let steps: TimeSteps

    static func strength(_ level: Int, of count: Int) -> Double {
        count < 2 ? 1 : 0.34 + 0.66 * Double(level - 1) / Double(count - 1)
    }

    var body: some View {
        let names = Array(steps.key.enumerated())
        ViewThatFits(in: .horizontal) {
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

    private func item(_ step: Int, _ name: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(.tint).opacity(Self.strength(step + 1, of: steps.count))
                .frame(width: 11, height: 11)
            Text(name).foregroundStyle(.secondary).fixedSize()
        }
    }
}

private extension Color {
    /// A page of the book, the pages under it, and the shadow at the crease.
    #if os(macOS)
    static let paper = Color(nsColor: .controlBackgroundColor)
    static let paperEdge = Color(nsColor: .separatorColor)
    static let paperShade = Color.black.opacity(0.2)
    #else
    static let paper = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.195, alpha: 1) : .white })
    static let paperEdge = Color(uiColor: UIColor { UIColor(white: $0.userInterfaceStyle == .dark ? 0.1 : 0.82, alpha: 1) })
    static let paperShade = Color(uiColor: UIColor { UIColor(white: 0, alpha: $0.userInterfaceStyle == .dark ? 0.5 : 0.18) })
    #endif
}
