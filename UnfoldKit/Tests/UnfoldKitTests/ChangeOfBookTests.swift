import Foundation
import Testing
@testable import UnfoldKit

@MainActor
final class FakeBackgroundTime: BackgroundTime {
    private(set) var begun = 0
    private(set) var isHeld = false
    private var ranOut: (() -> Void)?

    func begin(_ ranOut: @escaping @MainActor () -> Void) {
        begun += 1
        isHeld = true
        self.ranOut = ranOut
    }
    func end() {
        isHeld = false
        ranOut = nil
    }
    /// The system has waited long enough.
    func runOut() { ranOut?() }
}

/// A book ends on a locked phone: there is no sound until the next one plays, and Unfold runs only as
/// long as the system lets it.
@MainActor
struct ChangeOfBookTests {
    let clock = TestClock()
    let server: FakeServer
    let shelves: FakeShelves
    let here: ListeningPhone
    let background = FakeBackgroundTime()

    init() {
        server = FakeServer(clock)
        shelves = FakeShelves(server)
        for number in 1...12 { shelves.addBook("s\(number)", series: [("saga", "\(number)")]) }
        here = ListeningPhone(shelves, server, clock)
        here.player.background = background
    }

    /// Ends the book, and stops where the next one is being opened.
    private func endInto(_ next: String) async -> Task<Void, Never> {
        let opened = server.playsOpened.count
        here.player.seek(to: here.player.duration - 1)
        let ending = Task { await here.player.handle(.trackEnded(0)) }
        while !here.player.isMovingOn || (server.playsOpened.count == opened && server.answers(next)) { await Task.yield() }
        return ending
    }

    @Test func tenBooksInARowOnASlowConnection() async {
        await here.load()
        await here.play("s1")
        for number in 2...11 {
            let next = "s\(number)"
            server.answerPlay(of: next, .late)
            let ending = await endInto(next)
            #expect(background.isHeld)
            await ending.value
            #expect(here.playing == next && here.player.isPlaying)
            await here.phone.hear(2)
            #expect(!background.isHeld)
        }
        #expect(background.begun == 10 && server.playsOpened == (1...11).map { "s\($0)" })
        for number in 1...10 { #expect(server.row("s\(number)")?.isFinished == true) }
    }

    /// The next book is open, and its first sound has not come yet.
    @Test func theTimeIsKeptUntilThereIsSound() async {
        await here.load()
        await here.play("s1")
        here.phone.engine.isStalled = true
        await (await endInto("s2")).value
        await here.phone.hear(5)
        #expect(here.playing == "s2" && here.player.isWaiting && background.isHeld)
        here.phone.engine.isStalled = false
        await here.phone.hear(1)
        #expect(!background.isHeld)
    }

    @Test func pausingGivesTheTimeBack() async {
        await here.load()
        await here.play("s1")
        here.phone.engine.isStalled = true
        await (await endInto("s2")).value
        await here.player.pause()
        await here.phone.hear(1)
        #expect(!background.isHeld)
    }

    @Test func aServerThatNeverAnswersEndsTheWait() async {
        await here.load()
        await here.play("s1")
        server.answerPlay(of: "s2", .never)
        let ending = await endInto("s2")
        background.runOut()
        #expect(!background.isHeld && !here.player.isMovingOn && !here.player.isPlaying)
        #expect(here.playing == nil && here.player.finished?.libraryItemId == "s1")
        #expect(here.player.failure == "The next book took too long to open.")
        // The listener starts it later, and that one plays on.
        server.answerPlay(of: "s2", .normally)
        await here.play("s2")
        #expect(here.playing == "s2" && here.player.isPlaying && here.player.failure == nil)
        ending.cancel()
    }

    /// Unfold wakes up hours later, and the answer with it: no book may start by itself then.
    @Test func anAnswerAfterTheTimeRanOutStartsNothing() async {
        await here.load()
        await here.play("s1")
        server.answerPlay(of: "s2", .late)
        let ending = await endInto("s2")
        background.runOut()
        await ending.value
        await here.phone.callsEnd()
        #expect(here.playing == nil && !here.player.isPlaying && !here.phone.engine.playing)
        #expect(server.row("s1")?.isFinished == true && server.row("s2") == nil)
    }

    /// With nothing up next the finish still has to reach the server.
    @Test func theTimeIsKeptUntilTheServerHasTheFinish() async {
        await here.load()
        await here.play("s12")
        server.placesToTell = 0
        here.player.seek(to: here.player.duration - 1)
        let ending = Task { await here.player.handle(.trackEnded(0)) }
        while here.playing != nil { await Task.yield() }
        await here.phone.hear(1)
        #expect(background.isHeld)
        server.placesToTell = nil
        await ending.value
        #expect(!background.isHeld && server.row("s12")?.isFinished == true)
    }

    @Test func aDownloadedBookPlaysOnWithAServerThatNeverAnswers() async throws {
        try here.phone.download("s2")
        await here.load()
        await here.play("s1")
        server.answerPlay(of: "s2", .never)
        await (await endInto("s2")).value
        #expect(here.playing == "s2" && here.player.isPlaying)
    }

    /// The rough run (seeds 6 and 22): the listener chose another book between two, and the change that was
    /// called off took the sleep timer with it. The book would have played all night.
    @Test func anotherBookChosenInBetweenKeepsTheSleepTimer() async {
        await here.load()
        await here.play("s1")
        here.player.setSleep(.remaining(600))
        server.answerPlay(of: "s2", .late)
        let ending = await endInto("s2")
        // The book chosen takes longer than the one called off.
        server.slow = [.play]
        let choosing = Task { await here.player.play("s7") }
        await ending.value
        await choosing.value
        #expect(here.playing == "s7" && here.player.isPlaying && here.player.sleep == .remaining(600))
    }
}
