import Foundation
import Testing
@testable import UnfoldKit

/// A book begins as a stream and its download arrives while it plays: the file takes over at the next
/// Play or the next track, at the very place the stream had got to.
@MainActor
struct StreamToFileTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone
    private var player: Player { phone.player }
    private var engine: FakeAudioEngine { phone.engine }
    private var plays: String { engine.loaded.allSatisfy(\.isFileURL) ? "file" : "stream" }
    /// Where the audio is, in the book.
    private var sound: Double { [0, 600, 1200][engine.place.track] + engine.place.offset }

    init() {
        server = FakeServer(clock)
        server.addBook("book", tracks: [600, 600, 600])
        server.set(100, in: "book")
        phone = Phone(server, clock)
    }

    @Test func itWaitsForThePauseAndGoesOnFromTheSamePlace() async throws {
        await player.play("book")
        player.setSpeed(1.5)
        await phone.hear(30)
        try phone.download("book")
        await phone.hear(30)
        // Not in the middle of a sentence.
        #expect(engine.loads == 1 && plays == "stream")
        await player.pause()
        let place = player.elapsed
        #expect(place == 190 && server.time(in: "book") == 190)
        await player.resume()
        #expect(plays == "file" && engine.loads == 2 && engine.playing && engine.rate == 1.5)
        #expect(player.elapsed == place && sound == place)
        await phone.hear(20)
        #expect(player.elapsed == 220 && sound == 220)
        await player.pause()
        #expect(server.time(in: "book") == 220 && server.listened == 80)
        // The file is in use now, so nothing is loaded again.
        await player.resume()
        #expect(engine.loads == 2)
    }

    @Test func itTakesOverWhereATrackEnds() async throws {
        await player.play("book")
        player.seek(to: 590)
        try phone.download("book")
        await phone.hear(9)
        #expect(player.elapsed == 599 && plays == "stream")
        await phone.hear(1)
        #expect(plays == "file" && engine.playing && player.isPlaying && player.elapsed == 600 && sound == 600)
        await phone.hear(15)
        await player.pause()
        #expect(player.elapsed == 615 && sound == 615 && server.time(in: "book") == 615 && server.listened == 25)
    }

    /// The end of a track is told a little late: what was heard of the next one is not heard again.
    @Test func whatWasHeardOfTheNextTrackCounts() async throws {
        await player.play("book")
        try phone.download("book")
        clock.advance(3)
        engine.place = TrackPosition(track: 1, offset: 2)
        await player.handle(.trackEnded(0))
        #expect(plays == "file" && player.elapsed == 602 && sound == 602)
    }

    @Test func afterACallTheFileGoesOn() async throws {
        await player.play("book")
        await phone.hear(10)
        await player.handle(.stopped)
        try phone.download("book")
        // Loading now would make the engine forget the call, and the book would stay silent after it.
        #expect(engine.loads == 1)
        await player.handle(.mayResume)
        #expect(plays == "file" && player.isPlaying && player.elapsed == 110 && sound == 110)
    }

    @Test func aMoveWhilePausedIsKept() async throws {
        await player.play("book")
        await phone.hear(10)
        await player.pause()
        try phone.download("book")
        player.seek(to: 900)
        player.skip(by: 30)
        await player.resume()
        #expect(plays == "file" && player.elapsed == 930 && sound == 930)
    }

    @Test func anotherDevicesPlaceCountsAfterALongPause() async throws {
        await player.play("book")
        await phone.hear(30)
        await player.pause()
        try phone.download("book")
        clock.advance(3600)
        server.set(1500, in: "book")
        await player.resume()
        #expect(plays == "file" && player.elapsed == 1500 && sound == 1500 && player.movedFrom == 130)
    }

    /// The book was replaced on the server between the two: a place in one is not the same in the other.
    @Test func filesOfAnotherEditionAreNotUsed() async throws {
        await player.play("book")
        server.addBook("book", tracks: [500, 700, 600])
        try phone.download("book")
        await player.pause()
        await player.resume()
        #expect(plays == "stream" && engine.loads == 1)
    }

    /// A stream's address dies with its session, whether or not the book has come meanwhile.
    @Test func aRestartedServerLeavesNoDeadStream() async throws {
        await player.play("book")
        await phone.hear(15)
        try phone.download("book")
        server.restart()
        await phone.hear(15)
        #expect(plays == "file" && engine.playing && player.elapsed == 130 && sound == 130)
    }

    /// The same evening twice, streamed only and with the download arriving somewhere in it: the places
    /// are the same all the way.
    @Test(arguments: 1...40) func aDownloadChangesNoPlace(seed: Int) async throws {
        func evening(downloadAt arrival: Int?) async throws -> [Double] {
            var state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1
            func roll(_ sides: Int) -> Int {
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                return Int(state % UInt64(sides))
            }
            let clock = TestClock(), server = FakeServer(clock)
            server.addBook("book", tracks: Array(repeating: 200, count: 12))
            let phone = Phone(server, clock)
            await phone.player.play("book")
            var places: [Double] = []
            for step in 0..<30 where phone.player.session != nil {
                if step == arrival { try phone.download("book") }
                switch roll(6) {
                case 0...2: await phone.hear(1 + roll(150))
                case 3: await phone.player.toggle()
                case 4: phone.player.skip(by: [-300, -15, 30, 260][roll(4)])
                default:
                    await phone.player.pause()
                    clock.advance(Double(roll(200)))
                    await phone.player.resume()
                }
                await phone.player.settled()
                places += [phone.player.elapsed, server.time(in: "book") ?? 0]
                if phone.player.session != nil {
                    #expect(Double(phone.engine.place.track) * 200 + phone.engine.place.offset == phone.player.elapsed)
                }
            }
            let isStream = phone.engine.loaded.contains { !$0.isFileURL }
            if arrival != nil, phone.engine.loads > 1 { #expect(!isStream) }
            return places
        }
        let streamed = try await evening(downloadAt: nil), switched = try await evening(downloadAt: seed % 20)
        #expect(streamed == switched)
    }
}
