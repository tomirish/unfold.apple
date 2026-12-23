import Foundation
import Testing
@testable import UnfoldKit

@MainActor
private final class Writes { var sizes: [Int] = [] }

@MainActor
struct PlaybackHistoryTests {
    let clock = TestClock()
    let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold Tests/\(UUID().uuidString)/.history")
    private let writes = Writes()

    private func history() -> PlaybackHistory {
        let clock = self.clock, writes = self.writes
        return PlaybackHistory(folder: folder, now: { clock.date }) { data, url in
            MainActor.assumeIsolated { writes.sizes.append(data.count) }
            try data.write(to: url, options: .atomic)
        }
    }
    private func files() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
    }

    @Test func aJumpIsALineAndIsThereAfterUnfoldWasClosed() {
        history().moved(in: "book", from: 11405, to: 27840)
        let again = history()
        again.open("book")
        #expect(again.lines.map(\.kind) == [.jump])
        #expect(again.lines.first?.from == 11405 && again.lines.first?.to == 27840 && again.lines.first?.at == clock.date)
        again.open("other")
        #expect(again.lines.isEmpty && again.bookID == "other")
    }

    @Test func theNewestComesFirst() {
        let history = history()
        history.moved(in: "book", from: 10, to: 1000)
        history.note(.slept, in: "book", from: 1500, to: 1500)
        #expect(history.lines.map(\.kind) == [.slept, .jump])
    }

    @Test func smallSkipsInARowAreOneLine() {
        let history = history()
        for i in 0..<6 {
            history.moved(in: "book", from: 100 + Double(i) * 32, to: 130 + Double(i) * 32)
            clock.advance(2)
        }
        #expect(history.lines.count == 1)
        #expect(history.lines.first?.kind == .skip && history.lines.first?.from == 100 && history.lines.first?.to == 290)
        // Half a minute of listening is the end of the row.
        clock.advance(31)
        history.moved(in: "book", from: 321, to: 306)
        #expect(history.lines.map(\.from) == [321, 100])
    }

    @Test func aFarMoveOrASleepEndsTheRow() {
        let history = history()
        history.moved(in: "book", from: 100, to: 130)
        history.moved(in: "book", from: 130, to: 5000)
        history.moved(in: "book", from: 5000, to: 4985)
        history.note(.slept, in: "book", from: 4990, to: 4990)
        history.moved(in: "book", from: 4990, to: 5020)
        #expect(history.lines.map(\.kind) == [.skip, .slept, .skip, .jump, .skip])
    }

    @Test func movesThatComeToNothingAreNoLine() {
        let history = history()
        history.moved(in: "book", from: 100, to: 100.5)
        #expect(history.lines.isEmpty && writes.sizes.isEmpty)
        history.moved(in: "book", from: 100, to: 130)
        history.moved(in: "book", from: 130, to: 100)
        #expect(history.lines.isEmpty)
        history.moved(in: "book", from: 100, to: 130)
        #expect(history.lines.map(\.from) == [100])
    }

    @Test func aHundredLinesABook() {
        let history = history()
        for i in 0..<150 { history.moved(in: "book", from: 0, to: 1000 + Double(i)) }
        history.moved(in: "other", from: 0, to: 1000)
        history.open("book")
        #expect(history.lines.count == 100 && history.lines.first?.to == 1149 && history.lines.last?.to == 1050)
    }

    @Test func thirtyDays() {
        let first = history()
        first.moved(in: "old", from: 0, to: 1000)
        first.moved(in: "book", from: 0, to: 1000)
        clock.advance(20 * 86_400)
        first.moved(in: "book", from: 0, to: 2000)
        clock.advance(11 * 86_400)
        first.open("book")
        #expect(first.lines.map(\.to) == [2000])
        // The book nobody opens again leaves no file behind either.
        #expect(files().count == 2)
        _ = history()
        #expect(files() == ["book.json"])
    }

    @Test func signingOutLeavesNothing() {
        let history = history()
        history.moved(in: "book", from: 0, to: 1000)
        history.forgetAll()
        #expect(history.lines.isEmpty && history.bookID == nil && files().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
    }

    @Test func someoneElseSigningInFindsNothing() throws {
        let store = tempStore()
        store.claim(for: "u1")
        PlaybackHistory(store: store).moved(in: "book", from: 0, to: 1000)
        store.claim(for: "u1")
        let mine = PlaybackHistory(store: store)
        mine.open("book")
        #expect(mine.lines.count == 1)
        store.claim(for: "u2")
        let theirs = PlaybackHistory(store: store)
        theirs.open("book")
        #expect(theirs.lines.isEmpty)
    }

    /// A line of a kind a later version writes costs that line alone.
    @Test func anUnknownLineIsLeftOut() throws {
        let history = history()
        history.moved(in: "book", from: 0, to: 1000)
        history.moved(in: "book", from: 0, to: 2000)
        let url = folder.appending(path: "book.json")
        let text = try String(contentsOf: url, encoding: .utf8)
        let first = try #require(text.range(of: "\"jump\""))
        try text.replacingCharacters(in: first, with: "\"somethingNew\"").write(to: url, atomically: true, encoding: .utf8)
        let again = self.history()
        again.open("book")
        #expect(again.lines.count == 1)
    }

    /// The file stays small, and each skip is written once.
    @Test(arguments: [(10_000, 1.0), (300, 45)]) func tenThousandSkips(skips: Int, apart: Double) async {
        let history = history()
        var place = 50_000.0
        for i in 0..<skips {
            let to = place + (i % 3 == 0 ? -15 : 30)
            history.moved(in: "book", from: place, to: to)
            place = to
            clock.advance(apart)
            // Other tests run on the main actor too, and some of them look at the clock.
            await Task.yield()
        }
        #expect(history.lines.count == (apart == 1 ? 1 : 100))
        #expect(writes.sizes.count == skips && writes.sizes.max() ?? .max < 20_000)
        #expect(files() == ["book.json"])
    }
}

/// What the player tells the history.
@MainActor
struct HistoryOfListeningTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone
    let history: PlaybackHistory
    private var player: Player { phone.player }
    private var story: [String] {
        history.lines.reversed().map { "\($0.kind) \(Int($0.from)) \(Int($0.to))" }
    }

    init() async {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.set(1000, in: "book")
        phone = Phone(server, clock)
        let clock = self.clock
        history = PlaybackHistory(folder: phone.store.historyFolder, now: { clock.date })
        phone.player.history = history
        await phone.player.play("book")
    }

    @Test func listeningIsNoLine() async {
        await phone.hear(120)
        await player.pause()
        await player.resume()
        #expect(history.lines.isEmpty)
    }

    @Test func everyDoorAJumpGoesThrough() async {
        player.skip(by: 30)
        player.seek(to: 7000)
        player.slide(to: 500, in: nil)
        #expect(story == ["skip 1000 1030", "jump 1030 7000", "jump 7000 500"])
    }

    /// Going to a line's place is a line too, so that can be undone as well.
    @Test func goingBackToALineCanBeUndone() async {
        player.seek(to: 7000)
        await phone.hear(100)
        player.go(to: history.lines[0])
        #expect(player.elapsed == 1000)
        #expect(story == ["jump 1000 7000", "jump 7100 1000"])
        player.go(to: history.lines[0])
        #expect(player.elapsed == 7100)
    }

    @Test func sleepAndTheWayBackAfterIt() async {
        player.setSleep(.remaining(60))
        await phone.hear(60)
        #expect(story == ["slept 1060 1060"])
        clock.advance(28_800)
        await player.resume()
        #expect(story == ["slept 1060 1060", "rewind 1060 1030"])
        player.go(to: history.lines[1])
        #expect(player.elapsed == 1060)
    }

    @Test func anotherDevicesPlace() async {
        await player.pause()
        clock.advance(3600)
        server.set(5000, in: "book")
        await player.resume()
        #expect(story == ["otherDevice 1000 5000"])
        player.goBack()
        #expect(player.elapsed == 1000 && story.last == "jump 5000 1000")
    }

    @Test func aNewSessionAtTheSamePlaceIsNoLine() async {
        await phone.hear(20)
        await player.handle(.failed(0))
        #expect(player.isPlaying && history.lines.isEmpty)
    }

    /// No call to the server is made for it.
    @Test func theServerIsNotAsked() async {
        await player.pause()
        let asked = server.questions, plays = server.playsOpened.count
        history.open("book")
        history.moved(in: "book", from: 0, to: 5000)
        history.open("other")
        #expect(server.questions == asked && server.playsOpened.count == plays)
    }
}
