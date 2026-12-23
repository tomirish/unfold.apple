import Foundation
import Testing
@testable import UnfoldKit

struct SleepSettingsTests {
    private let defaults = UserDefaults(suiteName: "unfold-sleep-\(UUID().uuidString)")!
    private var settings: SleepSettings { SleepSettings(defaults: defaults) }

    @Test func startsWithThirtySecondsAndShakeOn() {
        #expect(settings.rewind == 30 && settings.isShakeOn && settings.ownMinutes == 20)
        #expect(SleepSettings.rewinds.first == 0 && SleepSettings.rewinds.last == 300 && SleepSettings.rewinds.contains(30))
    }

    @Test func keepsWhatIsChosen() {
        settings.rewind = 0
        settings.isShakeOn = false
        settings.ownMinutes = 25
        #expect(settings.rewind == 0 && !settings.isShakeOn && settings.ownMinutes == 25)
        settings.rewind = 9000
        settings.ownMinutes = 0
        #expect(settings.rewind == 300 && settings.ownMinutes == 1)
    }

    @Test func goesBackOnceForEachSleepAndOnlyFromThere() {
        settings.fellAsleep(in: "book", at: 500)
        #expect(settings.takeRewind(of: "other", from: 500) == 0)
        #expect(settings.takeRewind(of: "book", from: 500.4) == 30)
        #expect(settings.takeRewind(of: "book", from: 500) == 0)
        settings.fellAsleep(in: "book", at: 500)
        #expect(settings.takeRewind(of: "book", from: 700) == 0)
        #expect(settings.takeRewind(of: "book", from: 500) == 0)
        settings.fellAsleep(in: "book", at: 500)
        settings.forgetSleep()
        #expect(settings.takeRewind(of: "book", from: 500) == 0)
    }

    @Test func theLongerRewindCountsNeverBoth() {
        #expect(SleepRules.rewind(away: 20, afterSleep: 30) == 30)
        #expect(SleepRules.rewind(away: 30, afterSleep: 10) == 30)
        #expect(SleepRules.rewind(away: 5, afterSleep: 0) == 5)
    }
}

@MainActor
struct SleepTimerTests {
    let rig = PlayerRig()
    var engine: FakeAudioEngine { rig.engine }

    private func playing(at time: Double = 0) async -> Player {
        rig.api.startAt = time
        let player = rig.player()
        await player.play("book")
        return player
    }

    /// The sound goes on with the clock.
    private func hear(_ player: Player, _ seconds: Int) async {
        let lengths = FakePlaybackAPI.tracks.map(\.duration)
        for _ in 0..<seconds {
            _ = engine.advance(1, lengths: lengths)
            await rig.listen(player, 1)
        }
    }

    @Test func aLengthOfYourOwn() async {
        let player = await playing()
        player.sleep(inMinutes: 7)
        #expect(player.sleep == .remaining(420) && player.secondsToSleep == 420)
        player.sleep(inMinutes: 0)
        #expect(player.sleep == .remaining(60))
        player.sleep(inMinutes: 100_000)
        #expect(player.sleep == .remaining(720 * 60))
    }

    @Test func offersTheChaptersTheBookStillHas() async {
        let player = await playing(at: 40)
        player.setSpeed(2)
        #expect(player.chapterEnds() == [ChapterEnd(count: 1, title: "Part 1", secondsLeft: 5), ChapterEnd(count: 2, title: "Part 2", secondsLeft: 35),
                                         ChapterEnd(count: 3, title: "Part 3", secondsLeft: 70)])
        #expect(player.chapterEnds(2).map(\.count) == [1, 2])
        player.seek(to: 120)
        #expect(player.chapterEnds().map(\.count) == [1])
    }

    @Test func aBookWithoutChaptersOffersNone() async {
        rig.api.bookChapters = []
        let player = await playing(at: 40)
        #expect(player.chapterEnds().isEmpty)
        player.sleep(atEndOf: 1)
        #expect(player.sleep == .off)
    }

    @Test func stopsAtTheEndOfTheNextChapter() async {
        let player = await playing(at: 45)
        player.sleep(atEndOf: 2)
        #expect(player.sleep == .endOfChapter(1) && player.secondsToSleep == 65)
        await hear(player, 60)
        #expect(player.isPlaying && player.secondsToSleep == 5)
        await hear(player, 6)
        #expect(!player.isPlaying && player.sleep == .off)
    }

    @Test func moreChaptersThanThereAreEndsWithTheBook() async {
        let player = await playing(at: 120)
        player.sleep(atEndOf: 3)
        #expect(player.sleep == .endOfChapter(2) && player.secondsToSleep == 60)
    }

    /// The end is noticed on a clock that ticks once a second, and at 3x that is three seconds of the next chapter.
    @Test func theEndOfAChapterIsKeptToTheSecond() async {
        rig.sleep.rewind = 0
        let player = await playing(at: 49.3)
        player.setSpeed(3)
        player.sleepAtEndOfChapter()
        await hear(player, 1)
        #expect(!player.isPlaying && player.elapsed == 50)
        #expect(engine.position == TrackPosition(track: 1, offset: 0))
        #expect(rig.api.reports.last?.currentTime == 50)
    }

    @Test func fiveMoreMinutes() async {
        let player = await playing()
        player.addSleepTime()
        #expect(player.sleep == .off && player.secondsToSleep == nil)
        player.setSleep(.remaining(20))
        player.addSleepTime()
        #expect(player.sleep == .remaining(320))
    }

    @Test func fiveMoreMinutesAfterTheEndOfAChapter() async {
        let player = await playing(at: 40)
        player.setSpeed(2)
        player.sleepAtEndOfChapter()
        player.addSleepTime()
        #expect(player.sleep == .remaining(305))
    }

    /// Next Chapter used to stop the book when the timer was to stop it at the end of a chapter.
    @Test func aJumpDoesNotStopTheBook() async {
        let player = await playing(at: 10)
        player.sleepAtEndOfChapter()
        player.nextChapter()
        await hear(player, 2)
        #expect(player.isPlaying && player.sleep == .endOfChapter(1))
        player.previousChapter()
        #expect(player.sleep == .endOfChapter(1))
        await hear(player, 58)
        #expect(player.isPlaying)
    }

    /// The timer kept the number of a chapter of the book before, so another book ran on past its own.
    @Test func inAnotherBookItStopsAtTheChapterPlayingThere() async {
        let player = await playing(at: 120)
        player.sleepAtEndOfChapter()
        rig.api.startAt = 45
        await player.play("other")
        #expect(player.sleep == .endOfChapter(0))
        player.setSleep(.remaining(100))
        await player.play("third")
        #expect(player.sleep == .remaining(100))
    }

    // MARK: Going back after sleep

    private func asleep(at place: Double = 100) async -> Player {
        let player = await playing(at: place - 3)
        player.setSleep(.remaining(3))
        await hear(player, 3)
        #expect(!player.isPlaying && player.elapsed == place)
        return player
    }

    @Test func theTrueStoppingPlaceIsSavedAndPlayGoesBack() async {
        let player = await asleep()
        #expect(rig.api.reports.last?.currentTime == 100)
        await player.resume()
        #expect(player.elapsed == 70 && engine.position == TrackPosition(track: 1, offset: 20))
        await player.pause()
        #expect(rig.api.reports.last?.currentTime == 70 && rig.api.reports.last?.timeListened == 0)
        await player.resume()
        #expect(player.elapsed == 70)
    }

    @Test func goesBackOnlyAsFarAsChosen() async {
        rig.sleep.rewind = 0
        let player = await asleep()
        await player.resume()
        #expect(player.elapsed == 100)
    }

    @Test func neverBeforeTheBeginning() async {
        let player = await asleep(at: 12)
        await player.resume()
        #expect(player.elapsed == 0)
    }

    @Test func aPlaceChosenAfterSleepIsKept() async {
        let player = await asleep()
        player.skip(by: 30)
        await player.resume()
        #expect(player.elapsed == 130)
    }

    @Test func aPauseIsNoSleep() async {
        let player = await playing(at: 100)
        player.setSleep(.remaining(60))
        await player.pause()
        await player.resume()
        #expect(player.elapsed == 100)
    }
}

/// Sleep over a real night: the phone, the server and another device.
@MainActor
struct SleepOverNightTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone

    init() {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.set(1000, in: "book")
        phone = Phone(server, clock)
    }

    private func fallAsleep() async {
        await phone.player.play("book")
        phone.player.setSleep(.remaining(600))
        await phone.hear(600)
        #expect(!phone.player.isPlaying && server.time(in: "book") == 1600)
        clock.advance(28_800)
    }

    @Test func inTheMorningItGoesBack() async {
        await fallAsleep()
        #expect(server.time(in: "book") == 1600)
        await phone.player.resume()
        #expect(phone.player.elapsed == 1570)
    }

    /// iOS closes an app that has been silent for a while.
    @Test func alsoWhenUnfoldWasClosedMeanwhile() async {
        await fallAsleep()
        await phone.relaunch()
        await phone.player.play("book")
        #expect(phone.player.elapsed == 1570)
        await phone.player.stop()
        await phone.player.play("book")
        #expect(phone.player.elapsed == 1570)
    }

    @Test func notWhenAnotherDeviceMovedTheBookOn() async {
        await fallAsleep()
        server.set(5000, in: "book")
        await phone.player.resume()
        #expect(phone.player.elapsed == 5000)
    }

    @Test func withoutTheServerItGoesBackAndTheOtherDeviceStillWins() async {
        await fallAsleep()
        server.set(5000, in: "book")
        server.slow = [.place]
        await phone.player.resume()
        #expect(phone.player.elapsed == 1570)
        server.slow = []
        await phone.hear(20)
        #expect(phone.player.elapsed >= 5000)
    }
}
