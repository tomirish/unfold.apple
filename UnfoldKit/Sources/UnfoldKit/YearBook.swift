import Foundation

/// Where everything lies in the year's open book: January to June on the left page, July to December on
/// the right, each month a small calendar. In points, from the book's top left corner.
public struct YearBook: Equatable, Sendable {
    public let width: Double
    /// Where the pages meet.
    public let crease: Double
    /// Months beside each other on a page.
    public let columns: Int
    /// From one day to the next, and a day's own side.
    public let pitch: Double
    public var side: Double { pitch * 0.83 }

    /// How far a page's outer edge stands over the crease.
    public static let lean = 10.0
    static let outer = 13.0, gutter = 18.0, wide = 600.0
    private static let gap = 10.0, bottom = 16.0, rowGap = 8.0
    private static let widest = 24.0
    private let name: Double
    private let top: Double

    /// `name` is the height of a month's name, and `top` what lies over the first ones.
    public init(width: Double, crease: Double, name: Double, top: Double = 18) {
        self.width = width
        self.crease = crease
        self.name = name
        self.top = top
        let columns = width >= Self.wide ? 3 : 2
        self.columns = columns
        let narrow = min(crease, width - crease) - Self.outer - Self.gutter - Double(columns - 1) * Self.gap
        pitch = min(max(narrow / Double(columns * 7), 1), Self.widest)
    }

    private var rows: Int { 6 / columns }
    /// The name, and six weeks: the longest month needs as many.
    private var monthHeight: Double { name + 6 * pitch }

    public var height: Double {
        top + Double(rows) * monthHeight + Double(rows - 1) * Self.rowGap + Self.bottom
    }

    /// A month's place, name and all, 1 for January: what a finger can hit.
    public func place(ofMonth month: Int) -> CGRect {
        let place = (month - 1) % 6, isRight = month > 6
        let page = isRight ? width - crease : crease
        let step = (page - Self.outer - Self.gutter + Self.gap) / Double(columns)
        let left = isRight ? crease + Self.gutter : Self.outer
        return CGRect(x: left + Double(place % columns) * step, y: top + Double(place / columns) * (monthHeight + Self.rowGap),
                      width: step - Self.gap, height: monthHeight)
    }

    /// A day's square within its month's place, with this many places empty before the 1st.
    public func square(ofDay day: Int, blanks: Int) -> CGRect {
        let place = blanks + day - 1
        return CGRect(x: Double(place % 7) * pitch, y: name + Double(place / 7) * pitch, width: side, height: side)
    }

    /// An open iPhone Duo folds in the middle of its screen, and the pages meet there. In any other place
    /// they meet in the middle of the book. `left` is the book's own place on the screen.
    public static func crease(left: Double, width: Double, screen: Double) -> Double {
        let fold = screen / 2 - left
        return abs(fold - width / 2) <= width * 0.06 ? fold : width / 2
    }
}

/// Where the bars stand on the open book's two pages: the first half on the left one, the rest on the right,
/// and a year's months under them. In points, from the book's top left corner.
public struct StatsBook: Equatable, Sendable {
    public let width: Double
    public let crease: Double
    public let count: Int
    /// The year's months, under its bars.
    public let months: YearBook?
    /// From a full bar's top to the line they all stand on.
    public let top: Double
    public let base: Double
    public let height: Double

    /// `name` is the height of a line of words: under the bars, and over them with `hasTimes`.
    public init(width: Double, crease: Double, name: Double, count: Int, hasTimes: Bool, hasMonths: Bool) {
        self.width = width
        self.crease = crease
        self.count = count
        let isWide = width >= YearBook.wide
        top = 20 + (hasTimes ? name - 2 : 0)
        base = top + (hasMonths ? (isWide ? 80 : 64) : (isWide ? 124 : 112))
        let under = base + name + 4
        months = hasMonths ? YearBook(width: width, crease: crease, name: name, top: under + 6) : nil
        height = months?.height ?? under + 14
    }

    /// How many stand on the left page: one more than on the right when they don't come out even.
    public var left: Int { (count + 1) / 2 }

    /// The room a bar has, from its left to its right neighbour's.
    public func slot(_ index: Int) -> ClosedRange<Double> {
        let isLeft = index < left, place = Double(isLeft ? index : index - left), page = Double(isLeft ? left : count - left)
        let from = isLeft ? YearBook.outer : crease + YearBook.gutter, to = isLeft ? crease - YearBook.gutter : width - YearBook.outer
        let step = (to - from) / page
        return (from + place * step)...(from + (place + 1) * step)
    }

    /// The bar a finger means at this place: the nearest one on its page.
    public func bar(at x: Double) -> Int? {
        let page = x < crease ? 0..<left : left..<count
        return page.min { distance(from: x, to: $0) < distance(from: x, to: $1) }
    }

    private func distance(from x: Double, to index: Int) -> Double {
        let slot = slot(index)
        return max(slot.lowerBound - x, x - slot.upperBound, 0)
    }

    /// The same for all of them: the fuller page tells.
    public var barWidth: Double {
        guard count > 0 else { return 0 }
        let slots = [slot(0), slot(count - 1)].map { $0.upperBound - $0.lowerBound }
        return min(slots.min()! * 0.62, 44)
    }
}

/// The book opens once each time its page comes up, and then lies still.
@MainActor
@Observable
public final class BookOpening {
    private enum Phase: Equatable {
        case waiting, opening(Date), open
    }

    /// Seconds from a closed book to an open one. It lies closed for the first of them.
    public nonisolated static let length = 1.3
    private nonisolated static let rest = 0.25

    private var phase = Phase.waiting
    /// One more with every turn: the page runs a turn once.
    public private(set) var number = 0
    public var isOpen: Bool { phase == .open }

    private let now: @MainActor () -> Date
    private let wait: @MainActor (TimeInterval) async throws -> Void

    public init(now: @escaping @MainActor () -> Date = { Date() },
                wait: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.now = now
        self.wait = wait
    }

    /// The page comes up again: closed, until `run`.
    public func close() {
        phase = .waiting
        number += 1
    }

    /// Starts with the book on screen, not before. One that left the screen halfway does not start over.
    public func run(moves: Bool) async {
        guard moves, phase != .open else { return phase = .open }
        let start: Date
        if case .opening(let began) = phase { start = began } else { start = now() }
        phase = .opening(start)
        let left = Self.length - now().timeIntervalSince(start)
        if left > 0 { do { try await wait(left) } catch { return } }
        if phase == .opening(start) { phase = .open }
    }

    /// How far open it is at this moment: 0 is closed, 1 is flat.
    public func share(at date: Date) -> Double {
        switch phase {
        case .waiting: 0
        case .opening(let start): Self.share(after: date.timeIntervalSince(start))
        case .open: 1
        }
    }

    /// Slow at both ends, as a cover turned by hand.
    public nonisolated static func share(after time: TimeInterval) -> Double {
        let part = min(max((time - rest) / (length - rest), 0), 1)
        return part * part * (3 - 2 * part)
    }
}
