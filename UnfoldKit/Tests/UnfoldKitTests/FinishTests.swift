import Foundation
import Testing
@testable import UnfoldKit

/// Mark as Finished, and Undo, against the made-up server: it forgets the place of a book that is no
/// longer finished, as Audiobookshelf does.
@MainActor
struct FinishTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone

    init() {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.set(1000, in: "book")
        phone = Phone(server, clock)
    }

    private func model() -> FinishModel { FinishModel(player: phone.player, playback: phone.playback) }

    /// A minute into the book, at 1060.
    private func playing() async -> FinishModel {
        await phone.player.play("book")
        await phone.hear(60)
        return model()
    }

    private func isFinished() -> Bool { server.row("book")?.isFinished == true }

    @Test func markingStopsTheBookAndKeepsItsPlace() async {
        let finish = await playing()
        var told: [MediaProgress] = []
        phone.player.onPlace = { told.append($0) }
        phone.player.history = PlaybackHistory(store: phone.store)
        await finish.markFinished()
        #expect(phone.player.session == nil && !phone.engine.playing)
        #expect(finish.marked?.bookID == "book" && finish.marked?.place == 1060 && finish.marked?.title == "Three Parts")
        #expect(told.last?.isFinished == true && told.last?.currentTime == 1060)
        #expect(phone.player.history?.lines.first?.kind == .finished && phone.player.history?.lines.first?.from == 1060)
        await finish.settled()
        #expect(isFinished() && server.time(in: "book") == 1060)
        #expect(phone.store.listening.records().isEmpty)
        #expect(phone.store.place(of: "book")?.isFinished == true)
    }

    @Test func undoBringsThePlaceBack() async {
        let finish = await playing()
        var told: [MediaProgress] = []
        phone.player.onPlace = { told.append($0) }
        await finish.markFinished()
        await finish.settled()
        clock.advance(4)
        await finish.undo()
        #expect(finish.marked == nil)
        #expect(told.last?.isFinished == false && told.last?.currentTime == 1060)
        await finish.settled()
        #expect(!isFinished() && server.time(in: "book") == 1060)
        #expect(phone.store.listening.records().isEmpty)
        #expect(server.listened == 60)
        await phone.player.play("book")
        #expect(phone.player.elapsed == 1060)
    }

    /// Both taps while the first call is still on its way.
    @Test func undoAtOnce() async {
        let finish = await playing()
        server.slow = [.mark]
        await finish.markFinished()
        await finish.undo()
        server.slow = []
        await finish.settled()
        #expect(!isFinished() && server.time(in: "book") == 1060)
        #expect(phone.store.listening.records().isEmpty)
    }

    @Test func markedWithoutAConnection() async {
        let finish = await playing()
        server.signal = false
        await finish.markFinished()
        await finish.settled()
        #expect(!isFinished() && phone.store.place(of: "book")?.isFinished == true)
        await phone.relaunch()
        clock.advance(3600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(isFinished() && server.time(in: "book") == 1060)
        #expect(phone.store.listening.records().isEmpty)
    }

    @Test(arguments: [false, true]) func undoneWithoutAConnection(isMarkedThere: Bool) async {
        let finish = await playing()
        server.signal = isMarkedThere
        await finish.markFinished()
        await finish.settled()
        #expect(isFinished() == isMarkedThere)
        server.signal = false
        await finish.undo()
        await finish.settled()
        #expect(phone.store.place(of: "book")?.currentTime == 1060 && phone.store.place(of: "book")?.isFinished == false)
        await phone.relaunch()
        clock.advance(3600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(!isFinished() && server.time(in: "book") == 1060)
        #expect(phone.store.listening.records().isEmpty)
    }

    /// The server took the mark off, and with it the place, before the connection went.
    @Test func theConnectionGoesBetweenTheTwoCalls() async {
        let finish = await playing()
        await finish.markFinished()
        await finish.settled()
        server.answersLost = [.mark]
        await finish.undo()
        await finish.settled()
        server.answersLost = []
        #expect(server.time(in: "book") == 0)
        clock.advance(3600)
        await phone.comesToTheFront()
        #expect(!isFinished() && server.time(in: "book") == 1060)
        #expect(phone.store.listening.records().isEmpty)
    }

    @Test func playedAgainBetweenTheTwoCallsItIsAtItsPlace() async {
        let finish = await playing()
        await finish.markFinished()
        await finish.settled()
        server.answersLost = [.mark]
        await finish.undo()
        await finish.settled()
        await phone.player.play("book")
        #expect(phone.player.elapsed == 1060)
        server.answersLost = []
        await phone.hear(30)
        await phone.player.stop()
        #expect(!isFinished() && server.time(in: "book") == 1090)
    }

    /// Someone who starts the book again before the mark got through is listening to it.
    @Test func aBookPlayedAgainIsNotMarkedLater() async throws {
        try phone.download("book")
        let finish = await playing()
        server.signal = false
        await finish.markFinished()
        await finish.settled()
        await phone.player.play("book")
        #expect(phone.player.elapsed == 0)
        await phone.hear(400)
        await phone.player.stop()
        server.signal = true
        await phone.comesToTheFront()
        #expect(!isFinished() && server.time(in: "book") == 400)
        #expect(phone.store.listening.records().isEmpty)
    }

    @Test func undoWhenItAlreadyPlaysAgain() async {
        let finish = await playing()
        await finish.markFinished()
        await finish.settled()
        await phone.player.play("book")
        await phone.hear(3)
        await finish.undo()
        #expect(phone.player.isPlaying && phone.player.elapsed == 1060)
        await phone.hear(15)
        await phone.player.pause()
        #expect(!isFinished() && server.time(in: "book") == 1075)
    }

    /// Another device went on with the book while the undo waited for a connection.
    @Test func anotherDevicesLaterPlaceStands() async {
        let finish = await playing()
        await finish.markFinished()
        await finish.settled()
        server.signal = false
        await finish.undo()
        await finish.settled()
        clock.advance(3600)
        server.set(9000, in: "book")
        clock.advance(3600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(!isFinished() && server.time(in: "book") == 9000)
        #expect(phone.store.listening.records().isEmpty)
    }

    /// The practice server makes a row for a book that had none, at its beginning.
    @Test func aBookNeverHeardIsMarkedAndUndone() async {
        server.addBook("new", tracks: [600])
        await phone.player.play("new")
        let finish = model()
        await finish.markFinished()
        await finish.settled()
        #expect(server.row("new")?.isFinished == true && server.time(in: "new") == 0)
        await finish.undo()
        await finish.settled()
        #expect(server.row("new")?.isFinished == false && server.time(in: "new") == 0)
        #expect(phone.store.listening.records().isEmpty)
    }

    @Test func nothingToMarkOrUndo() async {
        let finish = model()
        await finish.markFinished()
        await finish.undo()
        #expect(finish.marked == nil && server.time(in: "book") == 1000 && !isFinished())
    }

    @Test func theTimeForUndoEnds() async {
        let finish = await playing()
        await finish.markFinished()
        await finish.settled()
        finish.forget()
        await finish.undo()
        #expect(finish.marked == nil && isFinished())
    }

    /// The library's answer from before the undo got through must not bring the mark back.
    @Test func continueListeningFollowsAtOnce() async {
        let library = LibraryModel(api: Shelf(server: server), defaults: UserDefaults(suiteName: "unfold-finish-\(UUID().uuidString)")!)
        let store = phone.store
        library.onProgress = { store.noteServerPlaces($0, for: "u1") }
        library.placeHere = { store.place(of: $0) }
        phone.player.onPlace = { library.note($0) }
        await library.load()
        let finish = await playing()
        await finish.markFinished()
        #expect(library.continueListening.isEmpty)
        await finish.settled()
        server.signal = false
        await finish.undo()
        #expect(library.continueListening.map(\.id) == ["book"])
        await finish.settled()
        server.signal = true
        await library.refreshPlaces()
        #expect(library.progress["book"]?.isFinished == false && library.progress["book"]?.currentTime == 1060)
    }
}
