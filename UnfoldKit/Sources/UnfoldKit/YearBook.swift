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
    private static let outer = 13.0, gutter = 18.0, gap = 10.0, top = 18.0, bottom = 16.0, rowGap = 8.0
    private static let widest = 24.0
    private let name: Double

    /// `name` is the height of a month's name.
    public init(width: Double, crease: Double, name: Double) {
        self.width = width
        self.crease = crease
        self.name = name
        let columns = width >= 600 ? 3 : 2
        self.columns = columns
        let narrow = min(crease, width - crease) - Self.outer - Self.gutter - Double(columns - 1) * Self.gap
        pitch = min(max(narrow / Double(columns * 7), 1), Self.widest)
    }

    private var rows: Int { 6 / columns }
    /// The name, and six weeks: the longest month needs as many.
    private var monthHeight: Double { name + 6 * pitch }

    public var height: Double {
        Self.top + Double(rows) * monthHeight + Double(rows - 1) * Self.rowGap + Self.bottom
    }

    /// A month's place, name and all, 1 for January: what a finger can hit.
    public func place(ofMonth month: Int) -> CGRect {
        let place = (month - 1) % 6, isRight = month > 6
        let page = isRight ? width - crease : crease
        let step = (page - Self.outer - Self.gutter + Self.gap) / Double(columns)
        let left = isRight ? crease + Self.gutter : Self.outer
        return CGRect(x: left + Double(place % columns) * step, y: Self.top + Double(place / columns) * (monthHeight + Self.rowGap),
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
