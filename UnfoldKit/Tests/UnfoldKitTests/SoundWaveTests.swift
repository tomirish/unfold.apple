import Foundation
import Testing
@testable import UnfoldKit

struct SoundWaveTests {
    private static let length = SoundWave.length(settlesAt: SoundWave.settlesAt)
    private static let month = (0..<30).map { Double($0 * 7 % 11) / 10 }
    private static let moments = stride(from: -0.1, through: 2, by: 1.0 / 120)

    @Test func endsAsTheRealDaysExactly() {
        let wave = SoundWave(heights: Self.month)
        for time in [Self.length, 2, 1000] {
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
        #expect(SoundWave.length(settlesAt: SoundWave.settlesAt) < 1.6)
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

    /// The bars from before shrink to the middle line and are gone before the wave is high.
    @Test(arguments: [0, 0.02, 0.5, 1]) func theBarsBeforeMakeRoom(height: Double) throws {
        #expect(SoundWave.leaving(height, at: 0) == SoundWave.Bar(bottom: 0, top: max(height, 0.03), wave: 0))
        var size = 1.0
        for time in stride(from: 0.0, to: 0.14, by: 1.0 / 120) {
            let bar = try #require(SoundWave.leaving(height, at: time))
            #expect(bar.bottom >= 0 && bar.top <= 1 && bar.top - bar.bottom <= size + 1e-9)
            size = bar.top - bar.bottom
        }
        #expect(SoundWave.leaving(height, at: 0.14) == nil)
        let wave = SoundWave(heights: Self.month)
        #expect(Self.month.indices.allSatisfy { wave.bar($0, at: 0.09).top - wave.bar($0, at: 0.09).bottom < 0.031 })
    }

    /// As long as the times are not there it goes on, and then it comes to rest as ever.
    @Test func aWaveThatWaitsIsAllWave() {
        let waiting = SoundWave(heights: Self.month, settlesAt: .infinity), then = SoundWave(heights: Self.month, settlesAt: 7)
        #expect(Self.month.indices.allSatisfy { waiting.bar($0, at: 60).wave == 1 && waiting.bar($0, at: 6.9) == then.bar($0, at: 6.9) })
        #expect(then.bar(29, at: SoundWave.length(settlesAt: 7)).top == then.heights[29])
        #expect(SoundWave.length(settlesAt: SoundWave.settlesSoonAt) < 1.2)
    }

    @Test func theSameDaysGiveTheSameWave() {
        let one = SoundWave(heights: Self.month), two = SoundWave(heights: Self.month)
        for time in Self.moments { for index in Self.month.indices { #expect(one.bar(index, at: time) == two.bar(index, at: time)) } }
    }
}

@MainActor
struct SoundWaveTurnTests {
    private static let length = SoundWave.length(settlesAt: SoundWave.settlesAt)
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1000)
        var waits: [TimeInterval] = []
        /// The screen it plays on goes away.
        var leaves = false
    }

    private func turn(_ clock: Clock) -> SoundWaveTurn {
        SoundWaveTurn(now: { clock.now }, wait: { clock.waits.append($0); clock.now += $0 })
    }

    @Test func playsOnceAndThenStandsStill() async {
        let clock = Clock(), turn = turn(clock)
        #expect(!turn.isStill && turn.time(at: clock.now + 50) == 0)
        await turn.run(moves: true)
        #expect(turn.isStill && clock.waits == [Self.length] && turn.time(at: clock.now) == .infinity)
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
        clock.leaves = true
        let turn = SoundWaveTurn(now: { clock.now }, wait: { left in
            clock.now += min(left, 0.5)
            if clock.leaves { throw CancellationError() }
            clock.waits.append(left)
        })
        await turn.run(moves: true)
        #expect(!turn.isStill && turn.time(at: clock.now) == 0.5)
        clock.leaves = false
        await turn.run(moves: true)
        #expect(turn.isStill && abs(clock.waits[0] - (Self.length - 0.5)) < 1e-6)
    }

    @Test func itWaitsForTimesThatAreNotThere() async {
        let clock = Clock(), turn = turn(clock)
        turn.play(waits: true)
        await turn.run(moves: true)
        #expect(!turn.isStill && clock.waits.isEmpty && turn.settlesAt == .infinity)
        clock.now += 4
        turn.settle()
        #expect(turn.settlesAt == 4 && turn.time(at: clock.now) == 4)
        await turn.run(moves: true)
        #expect(turn.isStill && clock.waits.count == 1 && abs(clock.waits[0] - (SoundWave.length(settlesAt: 4) - 4)) < 1e-6)
        // Nothing waits, nothing begins again.
        let number = turn.number
        turn.settle()
        #expect(turn.number == number && turn.isStill)
    }
}
