import Foundation
import Testing
@testable import UnfoldKit

/// Several plays of one book heard with no connection: the server gets them one after the other, and has
/// the last one's place in the end.
@MainActor
struct HeldPlaysTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone
    let finish: FinishModel

    init() throws {
        server = FakeServer(clock)
        server.addBook("book", tracks: [104_000])
        server.set(5520, in: "book")
        phone = Phone(server, clock)
        try phone.download("book")
        phone.loadLibrary("book")
        finish = FinishModel(player: phone.player, playback: phone.playback)
        clock.advance(60)
        server.signal = false
    }

    private func signalComesBack() async {
        clock.advance(5000)
        server.signal = true
        await phone.comesToTheFront()
        await phone.callsEnd()
    }

    /// Heard on to `place`, called finished there, and played again from the beginning.
    private func finishAndPlayAgain(at place: Double) async {
        await phone.player.play("book")
        await phone.hear(60)
        phone.player.seek(to: place)
        await phone.player.settled()
        await finish.markFinished()
        await finish.settled()
        clock.advance(20)
        await phone.player.play("book")
    }

    /// The place of the first play came to the server from here, and the last play did not know: it passed for
    /// another device's, and won.
    @Test func calledFinishedTwiceAndPlayedAgain() async {
        await finishAndPlayAgain(at: 99_000)
        await finish.markFinished()
        await finish.settled()
        clock.advance(20)
        await phone.player.play("book")
        phone.player.seek(to: 4950)
        await phone.hear(30)
        await phone.player.stop()
        await signalComesBack()
        #expect(server.time(in: "book") == 4980 && server.row("book")?.isFinished == false)
        #expect(server.listened == 90 && phone.store.listening.records().isEmpty)
    }

    /// The server stamps a book it had nothing of with its own time, which is later than when the rest was heard.
    @Test func undoAfterItWasPlayedAgain() async throws {
        server.signal = true
        server.addBook("new", tracks: [104_000])
        try phone.download("new")
        server.signal = false
        await phone.player.play("new")
        await phone.hear(60)
        phone.player.seek(to: 99_000)
        await phone.player.settled()
        await finish.markFinished()
        await finish.settled()
        clock.advance(20)
        await phone.player.play("new")
        await phone.hear(30)
        await phone.player.stop()
        clock.advance(5)
        await finish.undo()
        await finish.settled()
        await signalComesBack()
        #expect(server.time(in: "new") == 99_000 && server.row("new")?.isFinished == false)
        #expect(server.listened == 90 && phone.store.listening.records().isEmpty)
    }

    /// The same with the last play still open and paused when the signal comes back.
    @Test func theOpenPlayStaysWhereItIs() async {
        await finishAndPlayAgain(at: 99_000)
        await finish.markFinished()
        await finish.settled()
        clock.advance(20)
        await phone.player.play("book")
        await phone.player.pause()
        await phone.player.settled()
        clock.advance(5000)
        server.signal = true
        await phone.comesToTheFront()
        await phone.player.resume()
        await phone.player.settled()
        #expect(phone.player.elapsed == 0 && phone.player.movedFrom == nil)
        await phone.hear(30)
        await phone.player.stop()
        await phone.callsEnd()
        #expect(server.time(in: "book") == 30 && server.listened == 90)
    }

    /// Another device's place is still another device's after a play of here has gone up.
    @Test func anotherDeviceGoesOnFromTheFirstPlay() async {
        await finishAndPlayAgain(at: 99_000)
        await finish.markFinished()
        await finish.settled()
        clock.advance(20)
        await phone.player.play("book")
        phone.player.seek(to: 4950)
        await phone.hear(30)
        await phone.player.stop()
        clock.advance(600)
        server.set(20_000, in: "book")
        await signalComesBack()
        #expect(server.time(in: "book") == 20_000 && server.listened == 90)
    }

    // MARK: Taken off Continue Listening

    /// A place the server took, then one it did not get, and the book taken off Continue Listening. That
    /// stamps the server's row and leaves the place as it was.
    private func movedAndTakenOff() async throws {
        server.signal = true
        await phone.player.play("book")
        await phone.hear(30)
        #expect(server.time(in: "book") == 5550)
        server.signal = false
        phone.player.seek(to: 24_600)
        await phone.player.settled()
        await phone.player.stop()
        await phone.callsEnd()
        clock.advance(300)
        server.signal = true
        try await FakeConnection(server: server, user: "u1").hideFromContinueListening("book")
    }

    @Test func thePlaceStillGetsToTheServer() async throws {
        try await movedAndTakenOff()
        await phone.comesToTheFront()
        await phone.callsEnd()
        #expect(server.time(in: "book") == 24_600 && server.listened == 30)
        #expect(phone.store.listening.records().isEmpty)
    }

    @Test func theBookOpensAtThePlaceWithNoConnection() async throws {
        try await movedAndTakenOff()
        phone.loadLibrary("book")
        server.signal = false
        await phone.player.play("book")
        #expect(phone.player.elapsed == 24_600)
        await phone.player.stop()
    }

    // MARK: Called finished while the place is on its way

    /// The connection is back while the play that ended is still being closed, behind a call that hangs.
    @Test func theMarkWaitsForThePlace() async throws {
        await phone.player.play("book")
        await phone.hear(20)
        server.placesToTell = 0
        server.slow = [.mark]
        phone.player.seek(to: 24_600)
        let asked = server.questions
        while server.questions == asked { try await Task.sleep(for: .milliseconds(2)) }
        await finish.markFinished()
        server.placesToTell = nil
        try await Task.sleep(for: .milliseconds(200))
        server.signal = true
        await finish.settled()
        await phone.callsEnd()
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 24_600 && server.row("book")?.isFinished == true)
        #expect(server.listened == 20 && phone.store.listening.records().isEmpty)
    }
}
