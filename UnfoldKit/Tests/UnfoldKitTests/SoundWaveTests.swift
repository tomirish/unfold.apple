import Foundation
import Testing
@testable import UnfoldKit

struct SoundWaveTests {
    private static let month = (0..<30).map { Double($0 * 7 % 11) / 10 }
    private static let moments = stride(from: -0.1, through: 2, by: 1.0 / 120)

    @Test func endsAsTheRealDaysExactly() {
        let wave = SoundWave(heights: Self.month)
        for time in [SoundWave.length, 2, 1000] {
            for (index, height) in wave.heights.enumerated() {
                #expect(wave.bar(index, at: time) == SoundWave.Bar(bottom: 0, top: height, wave: 0))
            }
        }
    }

    @Test(arguments: [month, [0.4], [], Array(repeating: 0, count: 30), Array(repeating: 1, count: 7), [.nan, 3, -1, .infinity]])
    func noBarLeavesTheChart(heights: [Double]) {
        let wave = SoundWave(heights: heights)
        for time in Self.moments {
            for index in heights.indices {
                let bar = wave.bar(index, at: time)
                #expect(bar.bottom >= 0 && bar.top <= 1 && bar.top >= bar.bottom && (0...1).contains(bar.wave), "\(index) at \(time)")
            }
        }
    }

    @Test func startsAsAMovingWaveAroundTheMiddle() {
        let wave = SoundWave(heights: Self.month)
        for time in stride(from: 0.0, through: 0.6, by: 0.05) {
            for index in Self.month.indices {
                let bar = wave.bar(index, at: time)
                #expect(abs((bar.bottom + bar.top) / 2 - 0.5) < 1e-9 && bar.wave == 1)
            }
        }
        let sizes = Self.month.indices.map { wave.bar($0, at: 0.4).top - wave.bar($0, at: 0.4).bottom }
        #expect(sizes.max()! - sizes.min()! > 0.3)
        #expect(Self.month.indices.contains { abs(wave.bar($0, at: 0.4).top - wave.bar($0, at: 0.45).top) > 0.02 })
    }

    @Test func settlesFromLeftToRight() {
        let wave = SoundWave(heights: Self.month)
        let shares = Self.month.indices.map { wave.bar($0, at: 0.95).wave }
        #expect(shares == shares.sorted() && shares.first! < shares.last!)
        #expect(SoundWave.length < 1.6)
    }

    /// No bar may jump: least of all at the moment it stands still.
    @Test func noBarJumps() {
        let wave = SoundWave(heights: Self.month)
        for index in Self.month.indices {
            var last = wave.bar(index, at: 0)
            for time in stride(from: 1.0 / 120, through: 2, by: 1.0 / 120) {
                let bar = wave.bar(index, at: time)
                #expect(abs(bar.top - last.top) < 0.12 && abs(bar.bottom - last.bottom) < 0.12, "\(index) at \(time)")
                last = bar
            }
        }
    }

    @Test func theSameDaysGiveTheSameWave() {
        let one = SoundWave(heights: Self.month), two = SoundWave(heights: Self.month)
        for time in Self.moments { for index in Self.month.indices { #expect(one.bar(index, at: time) == two.bar(index, at: time)) } }
    }
}

@MainActor
struct SoundWaveTurnTests {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1000)
        var waits: [TimeInterval] = []
    }

    private func turn(_ clock: Clock) -> SoundWaveTurn {
        SoundWaveTurn(now: { clock.now }, wait: { clock.waits.append($0); clock.now += $0 })
    }

    @Test func playsOnceAndThenStandsStill() async {
        let clock = Clock(), turn = turn(clock)
        #expect(!turn.isStill && turn.time(at: clock.now + 50) == 0)
        await turn.run(moves: true)
        #expect(turn.isStill && clock.waits == [SoundWave.length] && turn.time(at: clock.now) == SoundWave.length)
        await turn.run(moves: true)
        #expect(clock.waits.count == 1)
    }

    @Test func playsAgainWhenOpenedAgain() async {
        let clock = Clock(), turn = turn(clock)
        await turn.run(moves: true)
        turn.play()
        #expect(!turn.isStill && turn.number == 1 && turn.time(at: clock.now) == 0)
        await turn.run(moves: true)
        #expect(turn.isStill && clock.waits.count == 2)
    }

    @Test func reduceMotionStandsStillAtOnce() async {
        let clock = Clock(), turn = turn(clock)
        await turn.run(moves: false)
        #expect(turn.isStill && clock.waits.isEmpty)
    }

    @Test func oneThatLeftTheScreenGoesOnWhereItWouldBe() async {
        let clock = Clock()
        var leaves = true
        let turn = SoundWaveTurn(now: { clock.now }, wait: { left in
            clock.now += min(left, 0.5)
            if leaves { throw CancellationError() }
            clock.waits.append(left)
        })
        await turn.run(moves: true)
        #expect(!turn.isStill && turn.time(at: clock.now) == 0.5)
        leaves = false
        await turn.run(moves: true)
        #expect(turn.isStill && abs(clock.waits[0] - (SoundWave.length - 0.5)) < 1e-6)
    }
}
