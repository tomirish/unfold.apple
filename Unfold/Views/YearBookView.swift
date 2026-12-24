import SwiftUI
import UnfoldKit

/// The year as an open book, six months on each page: the stronger a day's color, the longer the
/// listening. A tap on a month opens its calendar.
struct YearBookView: View {
    let summary: ListeningSummary
    let opening: BookOpening
    let page: (CalendarMonth) -> MonthView
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @ScaledMetric(relativeTo: .caption) private var name: CGFloat = 20
    /// A phone's, until the first layout tells.
    @State private var frame = CGRect(x: 16, y: 0, width: 370, height: 0)
    @State private var screen: CGFloat = 402

    /// What shows under a page: the pages below it.
    private static let edge: CGFloat = 5
    private var isStill: Bool { opening.isOpen || reduceMotion || hasVoiceOver }

    var body: some View {
        let book = YearBook(width: frame.width, crease: YearBook.crease(left: frame.minX, width: frame.width, screen: screen), name: min(name, 28))
        VStack(spacing: 10) {
            TimelineView(.animation(paused: isStill)) { moment in
                pages(book, share: isStill ? 1 : opening.share(at: moment.date))
            }
            .frame(height: book.height + Self.edge)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                // Its place down the page changes with every scroll and means nothing here.
                frame = CGRect(x: $0.minX, y: 0, width: $0.width, height: 0)
                screen = Self.screenWidth ?? $0.width
            }
            .task(id: opening.number) { await opening.run(moves: !reduceMotion && !hasVoiceOver) }
            ColorKey(steps: summary.steps).padding(.horizontal, 4)
        }
        .font(.caption)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// Closed, the book lies in the middle with its cover up. The cover turns over the crease, and its back
    /// is the left page.
    private func pages(_ book: YearBook, share: Double) -> some View {
        let left = book.crease, right = book.width - book.crease
        return ZStack(alignment: .topLeading) {
            paper(book, 7...12).frame(width: right).offset(x: left)
            if share < 0.5 {
                cover.frame(width: left)
                    .rotation3DEffect(.degrees(-180 * share), axis: (0, 1, 0), anchor: .leading, perspective: 0.3)
                    .offset(x: left)
            } else {
                paper(book, 1...6).frame(width: left)
                    .rotation3DEffect(.degrees(180 * (1 - share)), axis: (0, 1, 0), anchor: .trailing, perspective: 0.3)
            }
        }
        .frame(width: book.width, height: book.height + Self.edge, alignment: .topLeading)
        .offset(x: (1 - share) * (book.width - right) / -2)
    }

    private func paper(_ book: YearBook, _ months: ClosedRange<Int>) -> some View {
        let isRight = months.lowerBound > 6, shape = PaperShape(isRight: isRight)
        return ZStack(alignment: .topLeading) {
            shape.fill(Color.paperEdge).padding(.top, Self.edge)
            shape.fill(Color.paper).overlay { shape.fill(shade(isRight: isRight)) }.padding(.bottom, Self.edge)
            ForEach(months, id: \.self) { number in
                let place = book.place(ofMonth: number)
                month(summary.year.months[number - 1], book)
                    .frame(width: place.width, height: place.height, alignment: .topLeading)
                    .offset(x: place.minX - (isRight ? book.crease : 0), y: place.minY)
            }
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
                Text(String(summary.year.year)).font(.largeTitle.bold()).onAccent()
            }
            .overlay(alignment: .leading) {
                Rectangle().fill(.black.opacity(0.18)).frame(width: 2).padding(.leading, 14).padding(.vertical, YearBook.lean)
            }
            .padding(.bottom, Self.edge)
    }

    private func month(_ month: MonthTotal, _ book: YearBook) -> some View {
        let isAhead = month.month > summary.today.month
        return NavigationLink { page(month.month) } label: {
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

    /// The fold is the screen's, not the window's. The Mac has none.
    private static var screenWidth: CGFloat? {
        #if os(macOS)
        nil
        #else
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen.bounds.width }.first
        #endif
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
