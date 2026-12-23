import Foundation
import Testing
@testable import UnfoldKit

@MainActor
struct SleepFadeTests {
    let rig = PlayerRig()
    var engine: FakeAudioEngine { rig.engine }
    var shake: FakeShakeSensor { rig.shake }

    private func playing(at time: Double = 0, sleepIn seconds: Double) async -> Player {
        rig.api.startAt = time
        let player = rig.player()
        await player.play("book")
        player.setSleep(.remaining(seconds))
        return player
    }

    /// Fifteen seconds into the last thirty.
    private func fading() async -> Player {
        let player = await playing(sleepIn: 40)
        await rig.listen(player, 25)
        #expect(player.sleep == .remaining(15) && engine.volume < 0.5)
        return player
    }

    // MARK: The fade

    @Test func theLastThirtySecondsGetSofter() async {
        let player = await playing(sleepIn: 40)
        await rig.listen(player, 9)
        #expect(engine.volumes.isEmpty)
        await rig.listen(player, 30)
        let levels = engine.volumes.map(\.to)
        #expect(levels.count == 30 && levels.last == 0 && zip(levels, levels.dropFirst()).allSatisfy { $0 > $1 })
        // Each a slope to where the sound is to be at the next look, never a step.
        #expect(engine.volumes.allSatisfy { $0.over == 1 })
        #expect(levels.first ?? 0 > 0.9)
        await rig.listen(player, 1)
        #expect(!player.isPlaying)
    }

    /// The sound comes back only once it is off, or the last thing heard would be a word at full strength.
    @Test func asleepItIsBackAtFullForTheNextPlayButNotHeard() async {
        let player = await fading()
        await rig.listen(player, 15)
        #expect(!player.isPlaying && engine.volume == 1)
        #expect(engine.volumes.last?.over == 0 && engine.volumes.last?.heard == false)
        #expect(engine.volumes.dropLast().allSatisfy { $0.to < 1 })
    }

    @Test func pausedInTheFade() async {
        let player = await fading()
        await player.pause()
        #expect(engine.volume == 1 && engine.volumes.last?.heard == false)
        // Played again it starts at full strength, and gets softer over what is left.
        await player.resume()
        #expect(engine.volume > 0.8)
        await rig.listen(player, 15)
        #expect(!player.isPlaying && engine.volume == 1)
    }

    @Test(arguments: [true, false]) func aCallOrHeadphonesPulledOutInTheFade(isCall: Bool) async {
        let player = await fading()
        engine.playing = false
        await player.handle(.stopped)
        #expect(engine.volume == 1)
        if isCall { await player.handle(.mayResume) } else { await player.resume() }
        #expect(player.isPlaying && engine.volume > 0.8)
    }

    @Test func anotherBookInTheFade() async {
        let player = await fading()
        await player.stop()
        #expect(engine.volume == 1)
        player.setSleep(.off)
        await player.play("other")
        await rig.listen(player, 5)
        #expect(player.isPlaying && engine.volume == 1)
    }

    @Test func theBookEndsInTheFade() async {
        let player = await playing(at: 160, sleepIn: 25)
        engine.place = TrackPosition(track: 2, offset: 69)
        await rig.listen(player, 1)
        #expect(engine.volume < 1)
        await player.handle(.trackEnded(2))
        #expect(player.finished != nil && engine.volume == 1)
    }

    @Test func theAudioFailsForGoodInTheFade() async {
        let player = await fading()
        await player.handle(.cannotPlay(0))
        #expect(!player.isPlaying && engine.volume == 1)
    }

    /// The new session goes on at the same softness: no burst of sound for someone falling asleep.
    @Test func aNewSessionInTheFadeStaysSoft() async {
        let player = await fading()
        await player.handle(.failed(0))
        #expect(player.isPlaying && rig.api.opens == 2 && engine.volume < 0.5)
        #expect(engine.volumes.allSatisfy { $0.to < 1 })
    }

    @Test func theTimerOffOrLongerInTheFade() async {
        let player = await fading()
        player.setSleep(.off)
        #expect(engine.volume == 1 && engine.volumes.last?.heard == true)
        player.setSleep(.remaining(10))
        await rig.listen(player, 2)
        #expect(engine.volume < 1)
        player.addSleepTime()
        #expect(engine.volume == 1)
    }

    @Test func aJumpBackOutOfTheChaptersEnd() async {
        let player = await playing(at: 40, sleepIn: 0)
        player.sleepAtEndOfChapter()
        await rig.listen(player, 1)
        #expect(engine.volume < 1)
        player.previousChapter()
        #expect(engine.volume == 1)
        await rig.listen(player, 1)
        player.nextChapter()
        #expect(player.isPlaying && engine.volume == 1)
    }

    /// Nothing to hear while the stream loads: the timer waits, and the sound must not get softer meanwhile.
    @Test func aStreamThatRunsDryHoldsTheFade() async {
        let player = await fading()
        let level = engine.volume, sent = engine.volumes.count
        engine.isStalled = true
        await rig.listen(player, 60)
        #expect(player.sleep == .remaining(15) && engine.volume == level && engine.volumes.count == sent)
    }

    // MARK: Shake

    @Test func aShakeBringsTheSoundBackAndFiveMoreMinutes() async {
        let player = await fading()
        shake.shake()
        #expect(player.sleep == .remaining(315) && engine.volume == 1 && engine.volumes.last?.heard == true)
        #expect(!shake.isOn)
        shake.shake()
        #expect(player.sleep == .remaining(315))
    }

    @Test func theSensorIsOnOnlyInTheLastTwoMinutes() async {
        let player = await playing(sleepIn: 130)
        await rig.listen(player, 9)
        #expect(!shake.isOn)
        shake.shake()
        #expect(player.sleep == .remaining(121))
        await rig.listen(player, 1)
        #expect(shake.isOn && shake.starts == 1)
        await rig.listen(player, 100)
        #expect(shake.isOn && shake.starts == 1)
        await rig.listen(player, 20)
        #expect(!player.isPlaying && !shake.isOn)
    }

    @Test func theSensorIsNeverOnWhilePausedOrWithoutATimer() async {
        let player = await playing(sleepIn: 60)
        #expect(shake.isOn)
        await player.pause()
        #expect(!shake.isOn)
        await rig.listen(player, 30)
        #expect(!shake.isOn)
        await player.resume()
        #expect(shake.isOn)
        player.setSleep(.off)
        #expect(!shake.isOn)
        player.setSleep(.remaining(60))
        await player.stop()
        #expect(!shake.isOn)
    }

    @Test func theSensorStaysOffWhenShakeIsOff() async {
        rig.sleep.isShakeOn = false
        let player = await playing(sleepIn: 60)
        await rig.listen(player, 40)
        #expect(shake.starts == 0)
        rig.sleep.isShakeOn = true
        await rig.listen(player, 1)
        #expect(shake.isOn)
    }

    @Test func aShakeAtTheEndOfAChapterGoesOnFiveMinutesAfterIt() async {
        let player = await playing(at: 20, sleepIn: 0)
        player.sleepAtEndOfChapter()
        #expect(shake.isOn)
        shake.shake()
        #expect(player.sleep == .remaining(330))
    }

    // MARK: A thousand nights

    /// Any length, speed, pauses, calls, silences, skips, more time asked for and shakes: the book
    /// stops within a second of the time, never sooner, and the sound is back at full for the morning.
    @Test func aThousandNightsStopOnTime() async {
        var dice = Dice(20)
        rig.api.bookTracks = [AudioTrack(index: 1, duration: 1_000_000)]
        rig.api.bookChapters = []
        for night in 1...1000 {
            engine.isStalled = false
            engine.volumes = []
            let player = rig.player(syncEvery: 1e9)
            await player.play("book")
            player.setSpeed(BookSpeeds.choices[dice.roll(BookSpeeds.choices.count)])
            var wanted = Double(20 + dice.roll(300)) + Double(dice.roll(10)) / 10
            player.setSleep(.remaining(wanted))
            var heard = 0.0
            for second in 0..<20_000 where player.isPlaying {
                // Other tests run on the main actor too, and some of them look at the clock.
                if second % 20 == 0 { await Task.yield() }
                switch dice.roll(400) {
                case 0:
                    await player.pause()
                    rig.clock.advance(Double(dice.roll(50)))
                    await player.tick()
                    await player.resume()
                case 1:
                    engine.playing = false
                    await player.handle(.stopped)
                    #expect(engine.volume == 1 && !shake.isOn)
                    rig.clock.advance(Double(dice.roll(50)))
                    await player.handle(.mayResume)
                case 2: engine.isStalled.toggle()
                case 3: player.skip(by: dice.chance(50) ? 30 : -15)
                case 4 where dice.chance(20):
                    player.addSleepTime()
                    wanted += 300
                case 5...6 where wanted < 900:
                    if shake.isOn { wanted += 300 }
                    shake.shake()
                default: break
                }
                let isHeard = engine.state == .playing
                rig.clock.advance(1)
                if isHeard { engine.place.offset += player.speed }
                await player.tick()
                if isHeard { heard += 1 }
                if engine.isStalled, dice.chance(10) { engine.isStalled = false }
            }
            let isGood = !player.isPlaying && player.sleep == .off && heard >= wanted - 0.001 && heard < wanted + 1
                && engine.volume == 1 && !shake.isOn && !engine.playing
            #expect(isGood, "night \(night): \(heard) s heard of \(wanted), volume \(engine.volume)")
        }
    }
}

struct ShakeDetectorTests {
    /// Twenty readings a second.
    private func shakes(_ readings: [(Double, Double, Double)]) -> Int {
        var detector = ShakeDetector()
        return readings.enumerated().count { detector.feels($1.0, $1.1, $1.2, at: Double($0) / 20) }
    }
    private let still = [(Double, Double, Double)](repeating: (0, 0, -1), count: 20)
    /// To and fro three times in a second.
    private func shake(_ seconds: Int) -> [(Double, Double, Double)] {
        (0..<seconds * 20).map { (2.6 * sin(Double($0) / 20 * 2 * .pi * 3), 0, -1) }
    }

    @Test func aShakeCountsOnce() {
        #expect(shakes(still + shake(1) + still) == 1)
        #expect(shakes(still + shake(2) + still) == 1)
    }

    @Test func anotherOneCountsAfterThreeSeconds() {
        #expect(shakes(shake(1) + still + shake(1)) == 1)
        #expect(shakes(shake(1) + still + still + still + shake(1)) == 2)
    }

    /// Set down hard, or dropped on the bed: one knock.
    @Test func aKnockIsNoShake() {
        #expect(shakes(still + [(0, 0, -5), (0, 0, -2.8)] + still) == 0)
    }

    @Test func turningOverIsNoShake() {
        let turn = (0..<40).map { (1.3 * sin(Double($0) / 12), 0.0, -1.3 * cos(Double($0) / 12)) }
        #expect(shakes(still + turn + still) == 0)
    }

    @Test func aLyingPhoneIsStill() {
        #expect(shakes(still + still + still) == 0)
    }
}
