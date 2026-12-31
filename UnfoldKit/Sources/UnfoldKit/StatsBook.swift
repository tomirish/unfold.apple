import Foundation

/// Where the bars stand on the open book's two pages: the first half on the left one, the rest on the
/// right. In points, from the book's top left corner.
public struct StatsBook: Equatable, Sendable {
    public let width: Double
    public let crease: Double
    public let count: Int
    /// From a full bar's top to the line they all stand on.
    public let top: Double
    public let base: Double
    public let height: Double

    /// How far a page's outer edge stands over the crease.
    public static let lean = 10.0
    private static let outer = 13.0, gutter = 18.0

    /// `name` is the height of a line of words: under the bars, and over them with `hasTimes`.
    public init(width: Double, crease: Double, name: Double, count: Int, hasTimes: Bool) {
        self.width = width
        self.crease = crease
        self.count = count
        top = 20 + (hasTimes ? name - 2 : 0)
        base = top + (width >= 600 ? 124 : 112)
        height = base + name + 18
    }

    /// How many stand on the left page: one more than on the right when they don't come out even.
    public var left: Int { (count + 1) / 2 }

    /// The room a bar has, from its left to its right neighbour's.
    public func slot(_ index: Int) -> ClosedRange<Double> {
        let isLeft = index < left, place = Double(isLeft ? index : index - left), page = Double(isLeft ? left : count - left)
        let from = isLeft ? Self.outer : crease + Self.gutter, to = isLeft ? crease - Self.gutter : width - Self.outer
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
