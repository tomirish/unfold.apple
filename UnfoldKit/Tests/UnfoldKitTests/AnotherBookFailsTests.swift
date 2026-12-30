import Foundation
import Testing
@testable import UnfoldKit

/// Play on another book while one plays: the one playing stays until the other can be had, and what was
/// heard of it is counted once.
@MainActor
struct AnotherBookFailsTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone
    var player: Player { phone.player }

    init() {
        server = FakeServer(clock)
        server.addBook("one", tracks: [72000])
        server.addBook("two", tracks: [72000])
        phone = Phone(server, clock)
    }

    /// Asks for the other book, and comes back once the server has the question.
    private func ask(for book: String) async -> Task<Void, Never> {
        let asked = server.questions
        let asking = Task { await player.play(book) }
        while server.questions == asked { await Task.yield() }
        return asking
    }

    @Test(arguments: [false, true]) func withNoConnectionTheBookPlaysOn(isPaused: Bool) async {
        await player.play("one")
        await phone.hear(100)
        if isPaused { await player.pause() }
        server.signal = false
        await player.play("two")
        #expect(player.session?.libraryItemId == "one" && player.isPlaying == !isPaused)
        #expect(player.failure(of: "two") == "No connection. Downloaded books play without one." && player.failure(of: "one") == nil)
        #expect(player.failed?.told(of: "Part Two") == "Couldn't play “Part Two”. No connection. Downloaded books play without one.")
        if isPaused { await player.resume() }
        await phone.hear(50)
        server.signal = true
        await phone.hear(50)
        await player.stop()
        #expect(server.time(in: "one") == 200 && server.listened == 200 && server.playsOpened == ["one"])
    }

    /// The server is there and the book is not.
    @Test func aBookThatIsGoneStopsNothing() async {
        await player.play("one")
        await phone.hear(20)
        server.gone.insert("two")
        await player.play("two")
        #expect(player.session?.libraryItemId == "one" && player.isPlaying && player.failure(of: "two") == "Couldn't play this book.")
        #expect(player.failed?.told(of: "Part Two") == "Couldn't play “Part Two”.")
        // Nothing is said any more once a book plays.
        await player.play("one")
        server.gone = []
        await player.play("two")
        #expect(player.session?.libraryItemId == "two" && player.isPlaying && player.failed == nil)
    }

    @Test func aBookOnThisDeviceNeedsNoServer() async throws {
        try phone.download("two")
        await player.play("one")
        await phone.hear(20)
        server.signal = false
        await player.play("two")
        #expect(player.session?.libraryItemId == "two" && player.isPlaying && player.failed == nil)
        await phone.hear(30)
        server.signal = true
        await player.stop()
        await phone.comesToTheFront()
        #expect(server.time(in: "one") == 20 && server.time(in: "two") == 30 && server.listened == 50)
    }

    @Test func untilTheServerAnswersTheBookPlaysOn() async {
        await player.play("one")
        await phone.hear(20)
        server.placesToTell = 0
        let asking = await ask(for: "two")
        await phone.hearOn(40)
        #expect(player.session?.libraryItemId == "one" && player.isPlaying && player.elapsed == 60)
        server.placesToTell = nil
        await asking.value
        #expect(player.session?.libraryItemId == "two" && player.isPlaying)
        await phone.hear(10)
        await player.stop()
        #expect(server.time(in: "one") == 60 && server.time(in: "two") == 10 && server.listened == 70)
    }

    /// Pause means quiet, and after signing out nothing may begin.
    @Test(arguments: [false, true]) func whoStopsMeanwhileGetsNoOtherBook(forGood: Bool) async {
        await player.play("one")
        await phone.hear(20)
        server.placesToTell = 0
        let asking = await ask(for: "two")
        if forGood { _ = await player.leave() } else { await player.pause() }
        server.placesToTell = nil
        await asking.value
        #expect(!player.isPlaying && player.session?.libraryItemId == (forGood ? nil : "one") && server.playsOpened == ["one"])
    }

    @Test func theLastBookAskedForPlays() async {
        server.addBook("three", tracks: [72000])
        await player.play("one")
        server.placesToTell = 0
        let two = await ask(for: "two"), three = await ask(for: "three")
        server.placesToTell = nil
        await two.value
        await three.value
        #expect(player.session?.libraryItemId == "three" && server.playsOpened == ["one", "three"])
    }
}
