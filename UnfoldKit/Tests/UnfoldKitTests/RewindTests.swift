import Foundation
import Testing
@testable import UnfoldKit

/// Coming back to a book begins a little before where it stopped: once per stop, only by Play, and
/// never where somebody chose the place.
@MainActor
struct RewindTests {
    private let clock = TestClock()
    private let server: FakeServer
    private let phone: Phone
    private var player: Player { phone.player }

    init() {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        phone = Phone(server, clock, rewinds: true)
    }

    /// Heard to 11430 and paused there.
    private func pausedBook() async {
        server.set(11400, in: "book")
        await player.play("book")
        #expect(player.elapsed == 11400)
        await phone.hear(30)
        await player.pause()
        #expect(player.elapsed == 11430 && server.time(in: "book") == 11430)
    }

    @Test(arguments: [(0.0, 0.0), (9, 0), (10, 5), (60, 5), (300, 5), (301, 10), (3600, 10), (3601, 20), (86_400, 20), (86_401, 30), (9_000_000, 30)])
    func theLongerAwayTheFurtherBack(away: Double, back: Double) async {
        #expect(PlaybackSettings.rewind(after: away) == back)
        await pausedBook()
        clock.advance(away)
        await player.resume()
        #expect(player.isPlaying && player.elapsed == 11430 - back)
        #expect(phone.engine.position?.offset == 11430 - back)
    }

    @Test func theSettingTurnsItOff() async {
        phone.settings.rewinds = false
        await pausedBook()
        clock.advance(4000)
        await player.resume()
        #expect(player.elapsed == 11430)
    }

    @Test func thePlaceOnTheServerWaitsForPlay() async {
        await pausedBook()
        clock.advance(4000)
        await phone.comesToTheFront()
        #expect(player.elapsed == 11430 && server.time(in: "book") == 11430)
        await player.resume()
        await player.settled()
        #expect(player.elapsed == 11410 && server.time(in: "book") == 11430)
        await phone.hear(15)
        #expect(server.time(in: "book") == 11425)
    }

    @Test func timeListenedIsWhatWasHeard() async {
        await pausedBook()
        clock.advance(4000)
        await player.resume()
        await phone.hear(40)
        await player.stop()
        #expect(server.listened == 70)
    }

    /// Play, Pause, Play, with little heard between: each stop went back again, and the book walked
    /// backwards.
    @Test func playAndPauseAgainAndAgainDoesNotWalkBackwards() async {
        await pausedBook()
        for _ in 0..<10 {
            clock.advance(200)
            await player.resume()
            await phone.hear(2)
            await player.pause()
        }
        #expect(player.elapsed == 11427)
        clock.advance(200)
        await player.resume()
        #expect(player.elapsed == 11425)
    }

    @Test func playPressedTwiceGoesBackOnce() async {
        await pausedBook()
        clock.advance(30)
        await player.resume()
        await player.resume()
        await player.play("book")
        await player.pause()
        await player.resume()
        #expect(player.elapsed == 11425)
    }

    /// Goes on by itself when a call or the navigation's voice is over: nobody pressed Play.
    @Test(arguments: [5.0, 600]) func aCallThatEndsGoesOnWhereItWas(seconds: Double) async {
        await pausedBook()
        await player.resume()
        await phone.hear(5)
        await player.handle(.stopped)
        clock.advance(seconds)
        await player.handle(.mayResume)
        #expect(player.isPlaying && player.elapsed == 11435)
        // Pause after that is a stop of its own.
        await player.pause()
        clock.advance(120)
        await player.resume()
        #expect(player.elapsed == 11430)
    }

    @Test func aPlaceSomebodyChoseStays() async {
        await pausedBook()
        player.seek(to: 20_000)
        clock.advance(4000)
        await player.resume()
        #expect(player.elapsed == 20_000)
        await player.pause()
        clock.advance(30)
        player.skipBack()
        await player.resume()
        #expect(player.elapsed == 19_985)
    }

    @Test func aBookMovedByAnotherDeviceIsNotTouched() async {
        await pausedBook()
        clock.advance(4000)
        server.set(30_000, in: "book")
        await player.resume()
        #expect(player.elapsed == 30_000 && player.movedFrom == 11430)
        await phone.hear(15)
        #expect(server.time(in: "book") == 30_015)
    }

    @Test func withNoAnswerFromTheServerItGoesBackFromHere() async {
        await pausedBook()
        clock.advance(4000)
        server.signal = false
        await player.resume()
        #expect(player.isPlaying && player.elapsed == 11410)
        await phone.hear(30)
        server.signal = true
        await phone.hear(30)
        await player.pause()
        #expect(player.elapsed == 11470 && server.time(in: "book") == 11470)
    }

    @Test func itStopsAtTheStartOfTheBook() async {
        await player.play("book")
        await phone.hear(3)
        await player.pause()
        clock.advance(100_000)
        await player.resume()
        #expect(player.elapsed == 0 && player.isPlaying)
    }

    // MARK: Unfold was closed meanwhile

    @Test(arguments: [true, false]) func theSystemClosedUnfoldAndTheStopStillCounts(online: Bool) async throws {
        try phone.download("book")
        await pausedBook()
        clock.advance(4000)
        server.signal = online
        await phone.relaunch()
        await player.play("book")
        #expect(player.isPlaying && player.elapsed == 11410)
        #expect(server.time(in: "book") == 11430)
        // Again at once: no second time.
        await phone.hear(2)
        await phone.relaunch()
        await player.play("book")
        #expect(player.elapsed >= 11410)
    }

    @Test func closedAndOpenedAgainAndAgainDoesNotWalkBackwards() async {
        await pausedBook()
        for _ in 0..<5 {
            clock.advance(200)
            await player.stop()
            await phone.relaunch()
            await player.play("book")
            await phone.hear(2)
            await player.pause()
        }
        #expect(player.elapsed == 11427 && server.time(in: "book") == 11427)
    }

    @Test func anotherDeviceMovedItWhileUnfoldWasClosed() async {
        await pausedBook()
        clock.advance(4000)
        server.set(30_000, in: "book")
        await phone.relaunch()
        await player.play("book")
        #expect(player.elapsed == 30_000)
    }

    /// Chosen while paused, and Unfold closed: where to go on was said.
    @Test func aPlaceChosenBeforeUnfoldWasClosedStays() async {
        await pausedBook()
        player.seek(to: 20_000)
        await player.settled()
        await player.stop()
        clock.advance(100_000)
        await phone.relaunch()
        await player.play("book")
        #expect(player.elapsed == 20_000)
    }

    @Test func aBookNeverHeardHereOpensWhereTheServerSays() async {
        server.set(11400, in: "book")
        clock.advance(100_000)
        await player.play("book")
        #expect(player.elapsed == 11400)
    }

    // MARK: A play whose audio failed

    @Test func aPlayThatOpensAnewGoesBackOnceAndOnlyByPlay() async {
        await pausedBook()
        await player.resume()
        await phone.hear(5)
        // Opened again by itself: nobody was away.
        await player.handle(.failed(0))
        #expect(player.isPlaying && player.elapsed == 11435)
        await player.handle(.failed(0))
        #expect(!player.isPlaying)
        clock.advance(4000)
        await player.resume()
        #expect(player.isPlaying && player.elapsed == 11415)
    }
}
