import Foundation

/// The bars of Listening Stats start as a moving sound wave around their middle line and settle, from left to right,
/// into the real times. Shares of the chart's height, so nothing here knows a screen.
public struct SoundWave: Sendable, Equatable {
    /// A bar's ends, 0 at the chart's floor and 1 at its top, and how much of the wave it still is: 1 is all wave.
    public struct Bar: Sendable, Equatable {
        public let bottom: Double
        public let top: Double
        public let wave: Double
    }

    /// The bars' heights, from 0 to 1.
    public let heights: [Double]
    /// When the first bar begins to settle, in seconds. Until the real times are there it is never.
    public let settlesAt: Double

    public init(heights: [Double], settlesAt: Double = SoundWave.settlesAt) {
        self.settlesAt = settlesAt
        self.heights = heights.map { $0.isFinite ? min(max($0, 0), 1) : 0 }
    }

    /// The bars from before shrink to the middle line, and the wave rises out of what is left of them.
    private static let shrinksIn = 0.14
    private static let risesAfter = 0.09
    private static let settlesIn = 0.5
    /// The last bar starts this much after the first, however many there are.
    private static let spread = 0.32
    private static let risesIn = 0.18
    /// What a bar of the wave has at the least: a dot, not nothing.
    private static let least = 0.03

    /// As the page opens, and when another picture was asked for whose times are there already.
    public static let settlesAt = 0.74
    public static let settlesSoonAt = 0.35

    /// When every bar stands still, in seconds.
    public static func length(settlesAt: Double) -> Double { settlesAt + spread + settlesIn }

    public func bar(_ index: Int, at time: Double) -> Bar {
        let height = heights[index]
        guard time < Self.length(settlesAt: settlesAt) else { return Bar(bottom: 0, top: height, wave: 0) }
        let settling = time - settlesAt, time = max(time - Self.risesAfter, 0)
        let delay = heights.count > 1 ? Self.spread * Double(index) / Double(heights.count - 1) : 0
        let settled = Self.ease((settling - delay) / Self.settlesIn)
        guard settled < 1 else { return Bar(bottom: 0, top: height, wave: 0) }
        let moving = max(Self.wave(index, time) * Self.ease(time / Self.risesIn), Self.least)
        let size = moving * (1 - settled) + height * settled
        let middle = 0.5 * (1 - settled) + height / 2 * settled
        return Bar(bottom: max(middle - size / 2, 0), top: min(middle + size / 2, 1), wave: 1 - settled)
    }

    /// A bar of the range before this one on its way out, with `wave` the share it has gone. Nil once it has.
    public static func leaving(_ height: Double, at time: Double) -> Bar? {
        let gone = min(max(time / shrinksIn, 0), 1)
        guard gone < 1 else { return nil }
        let size = max(height * (1 - gone), least), middle = height / 2 * (1 - gone) + 0.5 * gone
        let bottom = max(middle - size / 2, 0)
        return Bar(bottom: bottom, top: bottom + size, wave: gone)
    }

    /// Three slow and fast swings over each other: from 0.1 to 0.9, and no two bars alike.
    private static func wave(_ index: Int, _ time: Double) -> Double {
        let i = Double(index)
        let swell = 0.35 + 0.65 * abs(sin(i * 0.31 + time * 5.3)) * abs(sin(i * 0.17 - time * 3.1 + 1))
        return 0.1 + 0.8 * swell * (0.45 + 0.55 * abs(sin(i * 1.7 + time * 9)))
    }

    private static func ease(_ share: Double) -> Double {
        let left = 1 - min(max(share, 0), 1)
        return 1 - left * left * left
    }
}

/// When the wave plays: as the page comes up, and each time it shows something else. Then the bars stand still.
@MainActor
@Observable
public final class SoundWaveTurn {
    private enum Phase: Equatable {
        case waiting, playing(Date), still
    }

    private var phase = Phase.waiting
    /// When the bars begin to settle, counted from the start of the turn.
    public private(set) var settlesAt = SoundWave.settlesAt
    /// One more with every turn: the chart runs a turn once.
    public private(set) var number = 0
    public var isStill: Bool { phase == .still }

    private let now: @MainActor () -> Date
    private let wait: @MainActor (TimeInterval) async throws -> Void

    public init(now: @escaping @MainActor () -> Date = { Date() },
                wait: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.now = now
        self.wait = wait
    }

    /// `waits` for times that are not there yet: the wave goes on until `settle`.
    public func play(waits: Bool = false) {
        phase = .waiting
        settlesAt = waits ? .infinity : SoundWave.settlesSoonAt
        number += 1
    }

    /// The times it waited for are there, or won't come.
    public func settle() {
        guard settlesAt == .infinity else { return }
        settlesAt = SoundWave.settlesSoonAt
        if case .playing(let start) = phase { settlesAt = max(settlesAt, now().timeIntervalSince(start)) }
        number += 1
    }

    /// Starts with the chart on screen, not before. One that left the screen halfway does not start over.
    public func run(moves: Bool) async {
        guard moves, phase != .still else { return phase = .still }
        let start: Date
        if case .playing(let began) = phase { start = began } else { start = now() }
        phase = .playing(start)
        guard settlesAt < .infinity else { return }
        let left = SoundWave.length(settlesAt: settlesAt) - now().timeIntervalSince(start)
        if left > 0 { do { try await wait(left) } catch { return } }
        if phase == .playing(start) { phase = .still }
    }

    /// Where the wave is at this moment.
    public func time(at date: Date) -> TimeInterval {
        switch phase {
        case .waiting: 0
        case .playing(let start): max(date.timeIntervalSince(start), 0)
        case .still: .infinity
        }
    }
}
