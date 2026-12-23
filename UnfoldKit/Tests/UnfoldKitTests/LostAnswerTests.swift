import Foundation
import Testing
@testable import UnfoldKit

/// The server took a place and Unfold never heard so. That place is this device's own: the rough run
/// (seeds 4 and 10) found it taken for another device's, and the book jumped back to it.
@MainActor
struct LostAnswerTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone

    init() {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.set(1000, in: "book")
        phone = Phone(server, clock)
    }

    /// The phone goes on after a long pause with no signal, from 1015 to 1030, and pauses. The server
    /// gets that place when the signal is back, and its answer is lost.
    private func loseAnAnswer() async {
        await phone.player.play("book")
        await phone.hear(15)
        await phone.player.pause()
        clock.advance(3600)
        server.signal = false
        await phone.player.resume()
        await phone.hear(15)
        await phone.player.pause()
        clock.advance(10)
        server.signal = true
        server.answersLost = [.local]
        await phone.comesToTheFront()
        server.answersLost = []
        #expect(server.time(in: "book") == 1030)
        #expect(phone.store.listening.records().count == 1)
    }

    @Test func theBookDoesNotJumpBack() async {
        await loseAnAnswer()
        await phone.player.resume()
        await phone.hear(30)
        #expect(phone.player.elapsed == 1060 && phone.player.movedFrom == nil)
        await phone.player.stop()
        #expect(server.time(in: "book") == 1060)
        #expect(phone.store.listening.records().isEmpty)
    }

    /// The slider was let go somewhere else, and Stop came before any listening there.
    @Test(arguments: [false, true]) func aPlaceChosenBeforeStoppingIsKept(slow: Bool) async {
        await loseAnAnswer()
        clock.advance(600)
        if slow { server.slow = [.place] }
        phone.player.seek(to: 32000)
        await phone.player.stop()
        server.slow = []
        #expect(server.time(in: "book") == 32000)
        await phone.player.play("book")
        #expect(phone.player.elapsed == 32000)
    }

    /// The phone goes on with no signal, and Unfold is closed.
    @Test func itIsKnownAfterUnfoldWasClosed() async {
        await loseAnAnswer()
        server.signal = false
        await phone.player.resume()
        await phone.hear(30)
        await phone.relaunch()
        server.signal = true
        clock.advance(3600)
        await phone.player.play("book")
        #expect(phone.player.elapsed == 1060)
        await phone.player.stop()
        #expect(server.time(in: "book") == 1060)
    }

    /// Another device began at the place whose answer was lost, and went further: it wins.
    @Test(arguments: [0, 30]) func anotherDeviceThatWentFurtherStillWins(heardHere: Int) async {
        await loseAnAnswer()
        server.signal = false
        await phone.player.resume()
        await phone.hear(heardHere)
        await phone.player.pause()
        let tablet = Phone(server, clock, name: "tablet")
        clock.advance(600)
        server.signal = true
        await tablet.player.play("book")
        #expect(tablet.player.elapsed == 1030)
        await tablet.hear(600)
        await tablet.player.stop()
        clock.advance(600)
        await phone.player.resume()
        #expect(phone.player.elapsed == 1630)
        #expect(phone.player.movedFrom == Double(1030 + heardHere))
        await phone.hear(15)
        #expect(server.time(in: "book") == 1645)
    }

    /// This phone was at a chapter's start too, and the server answered. Another device that goes back
    /// there is another device.
    @Test func anotherDeviceBackAtAChaptersStartWins() async {
        await phone.player.play("book")
        phone.player.seek(to: 3600)
        for _ in 0..<100 where server.time(in: "book") != 3600 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(server.time(in: "book") == 3600)
        await phone.player.settled()
        await phone.hear(60)
        await phone.player.pause()
        #expect(server.time(in: "book") == 3660)
        clock.advance(3600)
        server.set(3600, in: "book")
        clock.advance(600)
        await phone.player.resume()
        #expect(phone.player.elapsed == 3600 && phone.player.movedFrom == 3660)
        await phone.hear(15)
        #expect(server.time(in: "book") == 3615)
    }

    /// Somebody called the book finished at the very place whose answer was lost.
    @Test func aBookFinishedElsewhereStaysFinished() async {
        await loseAnAnswer()
        server.signal = false
        await phone.player.resume()
        await phone.hear(30)
        await phone.player.pause()
        clock.advance(600)
        server.set(1030, in: "book", finished: true)
        clock.advance(600)
        server.signal = true
        await phone.player.resume()
        await phone.hear(30)
        await phone.player.stop()
        #expect(server.row("book")?.isFinished == true && server.time(in: "book") == 1030)
    }

    /// The same for a phone that stops without playing on: the tablet's place stands.
    @Test(arguments: [5000, 1500, 200]) func anotherDevicesPlaceStandsWhenThisOneOnlyStops(place: Double) async {
        await loseAnAnswer()
        server.signal = false
        await phone.player.resume()
        await phone.hear(30)
        await phone.player.pause()
        clock.advance(600)
        server.set(place, in: "book")
        clock.advance(600)
        server.signal = true
        await phone.player.stop()
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == place)
    }

    /// Seeds 525 and 1111 of the random test. Both devices heard the same stretch with no signal, the
    /// phone last, and it stopped at a number the tablet had once tried to send. The tablet took that for
    /// its own place, whose answer got lost, and put its older one over it.
    @Test(arguments: [-90.0, 0, 7200]) func theSamePlaceHeardLaterElsewhereIsNotOurs(ahead: Double) async throws {
        let clock = TestClock()
        let server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.clockAhead = ahead
        server.set(1000, in: "book")
        let phone = Phone(server, clock, name: "phone"), tablet = Phone(server, clock, name: "tablet")
        for device in [phone, tablet] {
            try device.download("book")
            await device.player.play("book")
            await device.hear(15)
            await device.player.pause()
            await device.player.settled()
        }
        let start = tablet.player.elapsed
        server.signal = false
        await tablet.player.resume()
        await tablet.hear(900)
        await tablet.player.stop()
        clock.advance(600)
        // Ends where the tablet was after ten minutes.
        await phone.player.resume()
        phone.player.seek(to: start + 200)
        await phone.hear(400)
        await phone.player.stop()
        #expect(phone.store.listening.lastPlace(of: "book")?.time == start + 600)
        clock.advance(600)
        server.signal = true
        for device in [phone, tablet, phone, tablet] { await device.comesToTheFront() }
        #expect(server.time(in: "book") == start + 600)
        #expect(tablet.store.listening.records().isEmpty)
    }

    /// The same with a place the server did answer for: the tablet went on from it with no signal, and the
    /// phone stopped at that very number an hour later.
    @Test func theLastPlaceTheServerTookFromUsMayBeSomebodyElsesNow() async {
        server.clockAhead = 7200
        await phone.player.play("book")
        await phone.hear(30)
        await phone.player.pause()
        await phone.player.settled()
        #expect(server.time(in: "book") == 1030)
        server.signal = false
        await phone.player.resume()
        await phone.hear(600)
        await phone.player.stop()
        clock.advance(3600)
        server.set(1030, in: "book")
        clock.advance(600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 1030)
        #expect(phone.store.listening.records().isEmpty)
    }

    /// What an earlier Unfold wrote down has bare numbers. It must still be read: it holds listening.
    @Test func recordsFromBeforeAreStillRead() throws {
        var record = ListeningRecord(session: LocalSession(libraryItemId: "book", displayTitle: "", displayAuthor: "", duration: 72000,
                                                           startTime: 0, now: clock.date, device: testDevice))
        record.noteSent(1030, stamp: 5)
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        json["sentPlaces"] = [1015.5, 1030]
        let read = try JSONDecoder().decode(ListeningRecord.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(read.sentPlaces == [SentPlace(place: 1015.5, stamp: nil), SentPlace(place: 1030, stamp: nil)])
        #expect(try JSONDecoder().decode(ListeningRecord.self, from: JSONEncoder().encode(record)) == record)
    }
}
