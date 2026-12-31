import Foundation
import Testing
@testable import UnfoldKit

/// The rewind for having been away and the one after sleep are one rewind: the longer counts.
@MainActor
struct OneRewindTests {
    private let clock = TestClock()
    private let server: FakeServer
    private let phone: Phone
    private var player: Player { phone.player }

    init() {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.set(11400, in: "book")
        phone = Phone(server, clock, rewinds: true)
        phone.player.history = PlaybackHistory(folder: phone.store.historyFolder)
    }

    /// Asleep at 11430.
    private func fallAsleep() async {
        await player.play("book")
        player.setSleep(.remaining(30))
        await phone.hear(30)
        #expect(!player.isPlaying && player.elapsed == 11430)
    }

    /// Seconds away, the rewind after sleep, and how far back it goes.
    @Test(arguments: [(3.0, 30, 30.0), (28_800, 30, 30), (28_800, 10, 20), (28_800, 0, 20), (90_000, 15, 30), (28_800, 300, 300)])
    func theLongerOneCounts(away: Double, afterSleep: Int, back: Double) async {
        phone.sleep.rewind = afterSleep
        await fallAsleep()
        clock.advance(away)
        await player.resume()
        #expect(player.elapsed == 11430 - back && phone.engine.position?.offset == 11430 - back)
        #expect(player.history?.lines.map(\.kind) == [.rewind, .slept])
    }

    @Test(arguments: [3.0, 28_800]) func alsoWhenUnfoldWasClosed(away: Double) async {
        await fallAsleep()
        clock.advance(away)
        await phone.relaunch()
        await player.play("book")
        #expect(player.elapsed == 11400)
    }

    /// The switch is for coming back after a stop. Sleep has a choice of its own.
    @Test func theSwitchDoesNotTurnOffTheOneAfterSleep() async {
        phone.settings.rewinds = false
        await fallAsleep()
        clock.advance(28_800)
        await player.resume()
        #expect(player.elapsed == 11400)
        await phone.hear(30)
        await player.pause()
        clock.advance(4000)
        await player.resume()
        #expect(player.elapsed == 11430)
    }

    @Test func oncePerStop() async {
        await fallAsleep()
        clock.advance(28_800)
        await player.resume()
        await player.pause()
        clock.advance(28_800)
        await player.resume()
        #expect(player.elapsed == 11400)
    }

    @Test func aCallAfterSleepingIsNoPlay() async {
        await fallAsleep()
        await player.handle(.mayResume)
        #expect(player.isPlaying && player.elapsed == 11430)
    }

    /// The clock sees the end of a chapter up to three seconds late, and the place is put right. The
    /// stop has to be the right place, or coming back to it is taken for a place somebody chose.
    @Test func afterTheEndOfAChapterToo() async {
        let rig = PlayerRig()
        rig.settings.rewinds = true
        rig.sleep.rewind = 0
        rig.api.startAt = 49
        let player = rig.player()
        await player.play("book")
        player.setSpeed(3)
        player.sleep(atEndOf: 1)
        _ = rig.engine.advance(1, lengths: FakePlaybackAPI.tracks.map(\.duration))
        await rig.listen(player, 1)
        #expect(!player.isPlaying && player.elapsed == 50)
        rig.clock.advance(7200)
        await player.resume()
        #expect(player.elapsed == 30)
    }

    /// Going back a little at every Play must not push the jumps out of the history.
    @Test func rewindsInARowAreOneLine() async {
        await player.play("book")
        player.seek(to: 20_000)
        for _ in 0..<5 {
            await phone.hear(60)
            await player.pause()
            clock.advance(4000)
            await player.resume()
        }
        #expect(player.history?.lines.map(\.kind) == [.rewind, .jump])
    }
}

/// The next book begins by itself: at its own place, with no going back, and not when the listener
/// asked to sleep.
@MainActor
struct NextBookAndSleepTests {
    private let clock = TestClock()
    private let server: FakeServer
    private let shelves: FakeShelves
    private let here: ListeningPhone

    init() {
        server = FakeServer(clock)
        shelves = FakeShelves(server)
        for number in 1...3 { shelves.addBook("s\(number)", series: [("saga", "\(number)")]) }
        here = ListeningPhone(shelves, server, clock)
    }

    @Test func theEndOfAChapterIsTheEndOfTheNightAlsoInTheLastChapter() async {
        await here.load()
        await here.play("s1")
        here.player.setSleep(.endOfChapter(0))
        await here.hearTheEnd()
        #expect(here.player.session == nil && !here.player.isPlaying && here.player.sleep == .off)
        #expect(here.player.finished?.libraryItemId == "s1" && server.playsOpened == ["s1"])
        #expect(here.phone.engine.volume == 1)
    }

    @Test func aBookThatFollowsByItselfDoesNotGoBack() async {
        here.phone.settings.rewinds = true
        await here.load()
        await here.play("s2")
        await here.phone.hear(40)
        await here.player.pause()
        let place = here.player.elapsed
        clock.advance(100_000)
        await here.play("s1")
        await here.hearTheEnd()
        #expect(here.playing == "s2" && here.player.elapsed >= place && here.player.elapsed < place + 5)
    }

    /// The timer runs out in the first seconds of the next book.
    @Test func aTimerWithMinutesLeftStopsTheNextBookSoftly() async {
        await here.load()
        await here.play("s1")
        here.player.setSleep(.remaining(20))
        await here.hearTheEnd()
        #expect(here.playing == "s2" && here.player.isPlaying)
        await here.phone.hear(10)
        #expect(here.phone.engine.volume < 1)
        await here.phone.hear(12)
        #expect(!here.player.isPlaying && here.playing == "s2" && here.phone.engine.volume == 1)
    }

    @Test func theSeriesSpeedComesBeforeTheOneForNewBooks() async {
        here.phone.settings.newBookSpeed = 2
        await here.load()
        await here.play("s1")
        #expect(here.player.speed == 2)
        here.player.setSpeed(1.3)
        await here.hearTheEnd()
        #expect(here.playing == "s2" && here.player.speed == 1.3)
    }
}
