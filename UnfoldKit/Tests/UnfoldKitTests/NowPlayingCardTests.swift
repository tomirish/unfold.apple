import Foundation
import Testing
@testable import UnfoldKit

/// What the system is told to show outside Unfold, and how often.
@MainActor
struct NowPlayingCardTests {
    private let rig = PlayerRig()
    private let player: Player
    private let feed: NowPlayingFeed

    init() {
        let clock = rig.clock
        player = rig.player()
        feed = NowPlayingFeed(player: player, uptime: { clock.seconds })
    }

    private var card: NowPlayingCard? { if case .card(let card) = feed.update() { card } else { nil } }

    /// Ten hours in two files, and chapters of an hour.
    private func longBook(at place: Double = 0) async {
        rig.api.bookTracks = [AudioTrack(index: 1, duration: 18_000), AudioTrack(index: 2, duration: 18_000)]
        rig.api.bookChapters = (0..<10).map { Chapter(id: $0, start: Double($0) * 3600, end: Double($0 + 1) * 3600, title: "Part \($0 + 1)") }
        rig.api.startAt = place
        await player.play("book")
    }

    /// Plays on, looking once a second as the app does, and counts what the system is told.
    private func listen(_ seconds: Int) async -> Int {
        var told = 0
        for _ in 0..<seconds {
            rig.clock.advance(1)
            _ = rig.engine.advance(1, lengths: player.session?.audioTracks.map(\.duration) ?? [])
            await player.tick()
            if feed.update() != .same { told += 1 }
        }
        return told
    }

    @Test func theBarIsTheChapterAndTheLineTheWholeBook() async throws {
        rig.speeds.set(1.5, for: "book")
        await longBook(at: 12_600)
        let card = try #require(card)
        #expect(card.title == "Part 4" && card.line == hard("35% · 4 h 20 min left") && card.last == "Three Parts")
        #expect(card.elapsed == 1800 && card.length == 3600)
        #expect(card.speed == 1.5 && card.isMoving)
        #expect(feed.update() == .same)
    }

    @Test func aBookWithoutChaptersIsItsOwnTitle() async throws {
        await longBook()
        rig.api.bookChapters = []
        rig.api.startAt = 12_600
        await player.play("other")
        let card = try #require(card)
        #expect(card.title == "Three Parts" && card.line == hard("35% · 6 h 30 min left") && card.last == "Ben Example")
        #expect(card.elapsed == 12_600 && card.length == 36_000)
        feed.slide(to: 20_000)
        #expect(player.elapsed == 20_000)
    }

    /// Its length, whatever the speed, until something of it was heard.
    @Test func aBookAtItsBeginningHasItsLength() async throws {
        rig.speeds.set(2, for: "book")
        await longBook()
        #expect(try #require(card).line == hard("10 h"))
        player.skipForward()
        #expect(try #require(card).line == hard("0% · 5 h left"))
    }

    @Test func aChapterWithNoTitleHasItsNumber() async throws {
        await longBook()
        rig.api.bookChapters = [Chapter(id: 0, start: 0, end: 100, title: ""), Chapter(id: 1, start: 100, end: 36_000, title: " ")]
        rig.api.startAt = 200
        await player.play("other")
        #expect(try #require(card).title == "Chapter 2")
    }

    /// It was written every second, and a system told that often stops listening.
    @Test(arguments: [1.0, 1.25, 3]) func theSystemIsToldAtMostOnceAMinute(speed: Double) async {
        rig.speeds.set(speed, for: "book")
        await longBook()
        _ = feed.update()
        let told = await listen(1800)
        // One for each minute, and one for each new chapter.
        #expect(told <= 30 + Int(1800 * speed / 3600) + 1)
        #expect(told >= 28)
    }

    /// In a short book the percent changes several times a minute.
    @Test func thePercentWaitsForTheMinute() async {
        rig.api.startAt = 1
        await player.play("book")
        _ = feed.update()
        #expect(await listen(45) <= 1)
    }

    @Test func aNewChapterIsToldAtOnce() async throws {
        await longBook(at: 3590)
        _ = feed.update()
        #expect(await listen(9) <= 1)
        rig.clock.advance(1)
        _ = rig.engine.advance(1, lengths: [18_000, 18_000])
        await player.tick()
        let next = try #require(card)
        #expect(next.title == "Part 2" && next.elapsed == 0 && next.length == 3600)
    }

    @Test func everythingTheListenerDoesIsToldOnce() async throws {
        await longBook(at: 5000)
        _ = feed.update()
        player.skipForward()
        #expect(try #require(card).elapsed == 1430)
        #expect(feed.update() == .same)
        player.setSpeed(2)
        #expect(try #require(card).speed == 2)
        await player.pause()
        #expect(try #require(card).isMoving == false)
        #expect(feed.update() == .same)
    }

    @Test func aPausedHourTellsNothing() async {
        await longBook(at: 5000)
        await player.pause()
        _ = feed.update()
        #expect(await listen(3600) == 0)
    }

    @Test func theEndOfTheBookEmptiesItOnce() async {
        #expect(feed.update() == .same)
        await longBook()
        _ = feed.update()
        await player.stop()
        #expect(feed.update() == .empty)
        #expect(feed.update() == .same)
    }

    // MARK: Dragging the bar

    @Test func aDragStaysInTheChapterShown() async {
        await longBook(at: 5000)
        _ = feed.update()
        feed.slide(to: 600)
        #expect(player.elapsed == 4200)
        // The system has moved its bar by itself, so it is told where the book is.
        #expect(feed.update() != .same)
        feed.slide(to: 3600)
        #expect(player.elapsed == 7199 && player.chapterIndex == 1)
        feed.slide(to: 0)
        #expect(player.elapsed == 3600 && player.chapterIndex == 1)
    }

    /// The finger was on one chapter's bar while the sound went on into the next.
    @Test func aDragThatComesLateIsForTheChapterThatWasShown() async {
        await longBook(at: 7195)
        _ = feed.update()
        rig.clock.advance(10)
        _ = rig.engine.advance(10, lengths: [18_000, 18_000])
        await player.tick()
        #expect(player.chapterIndex == 2)
        feed.slide(to: 3000)
        #expect(player.elapsed == 6600 && player.chapterIndex == 1)
    }

    @Test func aDragForAnotherBookMovesNothing() async {
        await longBook(at: 5000)
        _ = feed.update()
        rig.api.startAt = 100
        await player.play("other")
        feed.slide(to: 3000)
        #expect(player.elapsed == 100)
    }

    @Test func aLockedBarIsPutBack() async {
        await longBook(at: 5000)
        _ = feed.update()
        rig.settings.isBarLocked = true
        feed.slide(to: 100)
        #expect(player.elapsed == 5000)
        #expect(feed.update() != .same)
    }
}
