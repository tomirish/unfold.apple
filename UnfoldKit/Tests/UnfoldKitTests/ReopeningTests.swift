import Foundation
import Testing
@testable import UnfoldKit

/// A play whose audio failed opens a new session. What is asked meanwhile must not get lost.
@MainActor
struct ReopeningTests {
    /// Seed 15 of the rough run: Play, Pause, a new place and Play while the server was still
    /// answering the first Play. It played from the old place.
    @Test func aPlaceChosenWhileTheBookReopensIsKept() async {
        let clock = TestClock()
        let server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.set(11400, in: "book")
        let phone = Phone(server, clock)
        await phone.player.play("book")
        await phone.player.handle(.failed(0))
        await phone.player.handle(.failed(0))
        #expect(!phone.player.isPlaying)

        server.answerPlay(of: "book", .late)
        let opened = server.playsOpened.count
        async let first: Void = phone.player.toggle()
        while server.playsOpened.count == opened { await Task.yield() }
        await phone.player.pause()
        phone.player.seek(to: 2293)
        // The second answer comes 60 ms after the first.
        try? await Task.sleep(for: .milliseconds(60))
        await phone.player.toggle()
        await first
        #expect(phone.player.isPlaying && phone.player.elapsed == 2293)
        await phone.hear(15)
        #expect(phone.player.elapsed == 2308)
        #expect(server.time(in: "book") == 2308)
    }

    /// Seed 60: the second Play got no answer at all. The place was then in nobody's hands.
    @Test func aPlaceChosenWhileTheBookFailsToReopenIsKept() async {
        let clock = TestClock()
        let server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.set(11400, in: "book")
        let phone = Phone(server, clock)
        await phone.player.play("book")
        await phone.player.handle(.failed(0))
        await phone.player.handle(.failed(0))

        server.answerPlay(of: "book", .held)
        let opened = server.playsOpened.count
        async let first: Void = phone.player.toggle()
        while server.playsOpened.count == opened { await Task.yield() }
        await phone.player.pause()
        phone.player.seek(to: 2293)
        server.answerPlay(of: "book", .error(.offline))
        await phone.player.toggle()
        server.letGo()
        await first
        #expect(!phone.player.isPlaying && phone.player.elapsed == 2293)
        await phone.player.stop()
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 2293)
        #expect(phone.store.listening.records().isEmpty)
    }

    /// Seed 18 of the rough run: a book the server had no place in, heard here with no connection, its
    /// download removed, and opened again while the server was too slow to say anything. It began anew.
    @Test func aPlaceTheServerNeverHeardOfIsWhereTheBookOpens() async throws {
        let clock = TestClock()
        let server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        let phone = Phone(server, clock)
        try phone.download("book")
        server.signal = false
        await phone.player.play("book")
        phone.player.seek(to: 9899)
        await phone.hear(20)
        await phone.player.stop()
        try phone.store.delete("book")
        server.signal = true
        server.slow = [.local, .place]
        await phone.player.play("book")
        #expect(phone.player.isPlaying && phone.player.elapsed == 9919)
        server.slow = []
        await phone.hear(30)
        await phone.player.stop()
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 9949)
    }

    /// A book at 11400 whose audio failed twice, so that it waits for Play.
    private func brokenBook() async -> (TestClock, FakeServer, Phone) {
        let clock = TestClock()
        let server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.set(11400, in: "book")
        let phone = Phone(server, clock)
        await phone.player.play("book")
        await phone.player.handle(.failed(0))
        await phone.player.handle(.failed(0))
        await phone.player.settled()
        #expect(!phone.player.isPlaying && phone.player.elapsed == 11400)
        return (clock, server, phone)
    }

    /// Seeds 30, 43 and 95: the skip got to the server with Pause, and was made again on the place
    /// that came back.
    @Test(arguments: [-15.0, 30]) func aSkipBeforePlayingAgainCountsOnce(by: Double) async {
        let (clock, server, phone) = await brokenBook()
        clock.advance(10)
        phone.player.skip(by: by)
        await phone.player.pause()
        #expect(server.time(in: "book") == 11400 + by)
        await phone.player.toggle()
        #expect(phone.player.isPlaying && phone.player.elapsed == 11400 + by)
        await phone.hear(15)
        #expect(server.time(in: "book") == 11415 + by)
    }

    /// Seed 141: Unfold was closed two minutes later, and the place was the old one.
    @Test func aPlaceChosenBeforeUnfoldIsClosedIsKept() async {
        let (clock, server, phone) = await brokenBook()
        server.signal = false
        phone.player.seek(to: 20000)
        await phone.callsEnd()
        await writtenDown(phone)
        clock.advance(120)
        await phone.relaunch()
        server.signal = true
        await phone.comesToTheFront()
        #expect(server.time(in: "book") == 20000)
    }

    /// Hours later the other device's place counts, and the skip is made from there.
    @Test func aSkipHoursLaterStartsFromTheOtherDevicesPlace() async {
        let (clock, server, phone) = await brokenBook()
        clock.advance(7200)
        server.set(15000, in: "book")
        clock.advance(600)
        phone.player.skip(by: 30)
        await phone.player.settled()
        await writtenDown(phone)
        #expect(server.time(in: "book") == 15000)
        await phone.player.toggle()
        #expect(phone.player.isPlaying && phone.player.elapsed == 15030)
    }

    /// The move was made long before the other device went on: it is not made again on top of that.
    @Test(arguments: [true, false]) func anOldMoveGivesWayToTheOtherDevice(choosing: Bool) async {
        let (clock, server, phone) = await brokenBook()
        if choosing { phone.player.seek(to: 20000) } else { phone.player.skip(by: 30) }
        await writtenDown(phone)
        clock.advance(3600)
        server.set(30000, in: "book")
        clock.advance(600)
        await phone.player.toggle()
        #expect(phone.player.isPlaying && phone.player.elapsed == 30000)
        await phone.hear(15)
        #expect(server.time(in: "book") == 30015)
    }

    /// Within the minute, and with nobody else listening, the move stands.
    @Test(arguments: [10.0, 50, 3600]) func aMoveStandsWhenNobodyElseListened(wait: Double) async {
        let (clock, server, phone) = await brokenBook()
        phone.player.seek(to: 20000)
        phone.player.skip(by: 30)
        await writtenDown(phone)
        clock.advance(wait)
        await phone.player.toggle()
        #expect(phone.player.isPlaying && phone.player.elapsed == 20030)
        await phone.hear(15)
        #expect(server.time(in: "book") == 20045)
    }

    /// Pause alone still leaves the new session ready for the next Play.
    @Test func pausingWhileTheBookReopensLeavesItReady() async {
        let clock = TestClock()
        let server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.set(11400, in: "book")
        let phone = Phone(server, clock)
        await phone.player.play("book")
        await phone.player.handle(.failed(0))
        await phone.player.handle(.failed(0))
        server.answerPlay(of: "book", .late)
        let opened = server.playsOpened.count
        async let first: Void = phone.player.toggle()
        while server.playsOpened.count == opened { await Task.yield() }
        await phone.player.pause()
        phone.player.seek(to: 2293)
        await first
        #expect(!phone.player.isPlaying && phone.player.elapsed == 2293)
        await phone.player.toggle()
        #expect(phone.player.isPlaying && phone.player.elapsed == 2293)
        #expect(server.playsOpened.count == opened + 1)
    }

    /// A move on a broken book is written down beside the tap; the story goes on once it is.
    private func writtenDown(_ phone: Phone) async {
        while phone.store.listening.records().first?.session.currentTime != phone.player.elapsed { await Task.yield() }
    }
}
