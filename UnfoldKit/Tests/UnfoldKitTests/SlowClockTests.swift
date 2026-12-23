import Foundation
import Testing
@testable import UnfoldKit

/// Unfold learns how far the server's clock is off by reading back a place it has just sent. On a slow
/// connection that answer came after it had stopped waiting, every time, and was thrown away.
@MainActor
struct SlowClockTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone

    init() {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.clockAhead = 7200
        server.set(1000, in: "book")
        phone = Phone(server, clock)
    }

    /// Heard with no signal: first on the tablet, then on the phone. The phone's place is the later one,
    /// and the server's clock is two hours ahead of both.
    @Test func theLaterListeningStandsAlsoWhenAnswersComeLate() async throws {
        let tablet = Phone(server, clock, name: "tablet")
        for device in [phone, tablet] { try device.download("book") }
        await tablet.player.play("book")
        await tablet.hear(15)
        await tablet.player.pause()

        await phone.player.play("book")
        server.placesToTell = 0
        await phone.hear(15)
        #expect(server.time(in: "book") == 1030)
        #expect(phone.store.listening.clockAhead == 0)
        // The answer comes now, with nobody waiting for it any more.
        server.placesToTell = nil
        for _ in 0..<500 where phone.store.listening.clockAhead == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(phone.store.listening.clockAhead == 7_200_000)

        server.signal = false
        await phone.player.pause()
        await tablet.player.resume()
        await tablet.hear(600)
        await tablet.player.stop()
        clock.advance(600)
        await phone.player.resume()
        await phone.hear(900)
        await phone.player.stop()
        clock.advance(600)
        server.signal = true
        for device in [tablet, phone, tablet, phone] { await device.comesToTheFront() }
        #expect(server.time(in: "book") == 1930)
        #expect(phone.store.listening.records().isEmpty)
    }
}
