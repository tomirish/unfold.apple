import Foundation
import Testing
@testable import UnfoldKit

/// The same numbers every time for the same seed.
private struct Dice {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1 }

    mutating func roll(_ sides: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % UInt64(sides))
    }
    mutating func chance(_ percent: Int) -> Bool { roll(100) < percent }
}

/// Two devices and one book, at random: plays, pauses, skips, lost signal, slow answers, server
/// restarts and Unfold being closed. Whoever listened last must find their place on the server.
///
/// An answer comes too late when the story says so, never because the Mac is busy (`StoryPatience`).
/// `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1` tries that: one thread for everything.
///
/// `UNFOLD_SEEDS=first-last` runs other seeds.
@MainActor
struct RandomListeningTests {
    nonisolated static let seeds: [Int] = {
        let ends = (ProcessInfo.processInfo.environment["UNFOLD_SEEDS"] ?? "").split(separator: "-").compactMap { Int($0) }
        return ends.count == 2 ? Array(ends[0]...ends[1]) : Array(1...60) + found
    }()

    /// Seeds past the first 60 that found something.
    nonisolated private static let found = [525, 1111, 2885, 3623, 4137, 5361, 5520, 5584, 6034, 6527, 6532]

    /// Where a device had got to, and for how long it had listened to get there.
    private struct Stretch {
        var device: Int
        var place: Double
        var heard: Double
        var until: Double
        /// Heard and paused with the server answering: nothing older may stand instead.
        var isSure = false
        /// Closing Unfold loses what was heard since the last save.
        var slack = 2.0
    }

    /// With going back a little after a stop, and without.
    @Test(arguments: seeds, [false, true]) func theLastToListenKeepsTheirPlace(seed: Int, rewinds: Bool) async throws {
        var dice = Dice(seed)
        let clock = TestClock()
        let server = FakeServer(clock, lag: .milliseconds(60))
        server.addBook("book", tracks: [100_000, 100_000])
        server.clockAhead = [-7200.0, -90, 0, 90, 7200][dice.roll(5)]
        let devices = [Phone(server, clock, name: "phone", rewinds: rewinds), Phone(server, clock, name: "tablet", rewinds: rewinds)]
        try devices[0].download("book")
        var story: [String] = ["clock \(server.clockAhead)"]
        var stretches: [Stretch] = []

        // A pause of more than a minute begins the count of what was heard again, as it does in the app.
        func note(_ device: Int, heard: Double, isSure: Bool = false) {
            let place = devices[device].player.elapsed
            defer {
                stretches[stretches.count - 1].isSure = isSure
                stretches[stretches.count - 1].until = clock.seconds
            }
            if heard > 0, let last = stretches.last, last.device == device, clock.seconds - heard - last.until <= 60 {
                stretches[stretches.count - 1].place = place
                stretches[stretches.count - 1].heard += heard
            } else {
                stretches.append(Stretch(device: device, place: place, heard: heard, until: 0))
            }
        }

        // Both have been used before, online, so each knows the server's clock.
        for device in devices.indices {
            await devices[device].player.play("book")
            await devices[device].hear(400)
            await devices[device].player.pause()
            note(device, heard: 400, isSure: true)
            clock.advance(120)
        }

        for _ in 0..<(8 + dice.roll(20)) {
            let which = dice.roll(2)
            let device = devices[which], other = devices[1 - which]
            switch dice.roll(12) {
            case 0...4:
                await other.player.pause()
                if device.player.session == nil { await device.player.play("book") } else { await device.player.resume() }
                guard device.player.isPlaying else { story.append("\(which) could not play"); break }
                let from = device.player.elapsed
                let seconds = dice.chance(40) ? 1 + dice.roll(280) : 320 + dice.roll(900)
                await device.hearOn(seconds)
                let isPaused = dice.chance(70)
                if isPaused { await device.player.pause() }
                // A device that has just followed the other one heard this before it got there (seed 5533).
                let hasFollowed = device.player.movedFrom != nil
                note(which, heard: Double(seconds), isSure: isPaused && !hasFollowed && server.signal && server.slow.isEmpty)
                story.append("\(which) heard \(seconds) from \(from), now \(device.player.elapsed)")
            case 5:
                await device.player.pause()
                story.append("\(which) paused at \(device.player.elapsed)")
            case 6:
                guard device.player.session != nil else { break }
                let by = [-300.0, -15, 30, 900][dice.roll(4)]
                device.player.skip(by: by)
                await device.player.settled()
                note(which, heard: 0)
                story.append("\(which) skipped \(by) to \(device.player.elapsed)")
            case 7:
                server.signal.toggle()
                story.append("signal \(server.signal)")
            case 8:
                server.slow = Set(FakeServer.Route.allCases.filter { _ in dice.chance(40) })
                story.append("slow \(server.slow)")
            case 9:
                server.restart()
                story.append("restart")
            case 10:
                await device.player.stop()
                story.append("\(which) stopped")
            default:
                if dice.chance(50) {
                    // In the app a call gives up after 15 seconds. The clock here would let one arrive
                    // minutes after Unfold was closed (seeds 3623 and 5361).
                    await device.callsEnd()
                    device.engine.playing = false
                    await device.relaunch()
                    if let last = stretches.lastIndex(where: { $0.device == which }) { stretches[last].slack = 17 }
                    story.append("\(which) closed and opened")
                } else {
                    let away = Double(30 + dice.roll(7200))
                    for device in devices where device.player.isPlaying { await device.player.pause() }
                    clock.advance(away)
                    story.append("\(away) s pass")
                }
            }
        }

        for device in devices { await device.player.pause() }
        server.signal = true
        server.slow = []
        for device in devices { await device.player.settled() }
        clock.advance(30)
        for device in devices { await device.player.stop() }
        for device in devices + devices { await device.comesToTheFront() }

        // Under five minutes on a device that had lost track of the server gives way to what the
        // other device did, and a move with nothing heard after it is not listening.
        var allowed: [Stretch] = []
        for stretch in stretches.reversed() {
            allowed.append(stretch)
            if stretch.isSure || stretch.heard >= ListeningRecord.decisive { break }
        }
        let place = try #require(server.time(in: "book"))
        #expect(allowed.contains { abs($0.place - place) <= $0.slack },
                "seed \(seed), rewinds \(rewinds): the server has \(place), not one of \(allowed.map(\.place))\n\(story.joined(separator: "\n"))")
        for device in devices { #expect(device.store.listening.records().isEmpty) }
    }
}
