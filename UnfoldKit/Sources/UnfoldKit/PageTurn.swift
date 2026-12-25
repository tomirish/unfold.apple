import Foundation

/// A page of the book turning from the present time to the one before it, or back: by itself after a tap, or
/// held by a finger and let go. Its share is 0 while the later pages lie open and 1 with the earlier ones.
@MainActor
@Observable
public final class PageTurn {
    private enum Phase: Equatable {
        case still, held(Double), turning(from: Double, to: Double, start: Date)
    }

    /// Seconds for a whole page.
    public nonisolated static let length = 0.6
    private var phase = Phase.still
    /// One more with every page let go: the book runs each once.
    public private(set) var number = 0
    public var isStill: Bool { phase == .still }
    /// Whether it moves by itself.
    public var isTurning: Bool { if case .turning = phase { true } else { false } }

    private let now: @MainActor () -> Date
    private let wait: @MainActor (TimeInterval) async throws -> Void

    public init(now: @escaping @MainActor () -> Date = { Date() },
                wait: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.now = now
        self.wait = wait
    }

    public func hold(at share: Double) { phase = .held(min(max(share, 0), 1)) }

    /// Lets it go from this share, or from where it is held, to lie on one side.
    public func letGo(from share: Double? = nil, toEarlier: Bool) {
        phase = .turning(from: share ?? self.share(at: now()), to: toEarlier ? 1 : 0, start: now())
        number += 1
    }

    public func stop() { phase = .still }

    /// Until it lies.
    public func run() async {
        guard case .turning(let from, let to, let start) = phase else { return }
        let left = Self.time(from, to) - now().timeIntervalSince(start)
        if left > 0 { do { try await wait(left) } catch { return } }
        if phase == .turning(from: from, to: to, start: start) { phase = .still }
    }

    public func share(at date: Date) -> Double {
        switch phase {
        case .still: return 0
        case .held(let share): return share
        case .turning(let from, let to, let start):
            let part = min(max(date.timeIntervalSince(start) / Self.time(from, to), 0), 1)
            // From rest it is slow at both ends; out of a hand it goes on at once.
            return from + (to - from) * (from == 0 || from == 1 ? part * part * (3 - 2 * part) : 1 - (1 - part) * (1 - part))
        }
    }

    /// What is left of a page takes less time, and never none.
    private nonisolated static func time(_ from: Double, _ to: Double) -> TimeInterval { length * max(abs(to - from), 0.3) }

    /// Whether a page held at this share goes on when the finger lifts: past the middle, or with a flick.
    /// `speed` is in pages a second, more than 0 towards the earlier pages.
    public nonisolated static func goesToEarlier(from share: Double, speed: Double) -> Bool { share + speed * 0.25 > 0.5 }
}
