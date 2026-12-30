import Foundation
import Testing
@testable import UnfoldKit

/// Mark as Finished on a book's page or in the menu of its cover, for a book that is not playing, with the
/// library, Up Next and the downloads put together as the app does it.
@MainActor
struct FinishedElsewhereTests {
    let device = DownloadingPhone(.off)
    let finish: FinishModel

    init() {
        finish = FinishModel(player: device.here.player, playback: device.here.phone.playback)
        let finish = finish
        device.ahead.undoable = { finish.marked?.bookID }
    }

    private var server: FakeServer { device.server }
    private var phone: Phone { device.here.phone }
    private var library: LibraryModel { device.here.library }

    private func book(_ id: String) -> MarkedBook { MarkedBook(id: id, title: "Title \(id)", author: "Ben Example", duration: 600) }
    private func isFinished(_ id: String) -> Bool { server.row(id)?.isFinished == true }
    private func isInProgress(_ id: String) -> Bool { library.continueListening.contains { $0.id == id } }

    /// Nothing waits, nothing was heard, and no play was ever opened on the server.
    private func expectOnlyMarks(at place: SourceLocation = #_sourceLocation) {
        #expect(phone.store.listening.records().isEmpty, sourceLocation: place)
        #expect(server.listened == 0 && server.playsOpened.isEmpty && server.booksSynced.isEmpty, sourceLocation: place)
        #expect(device.here.player.session == nil && !phone.engine.playing, sourceLocation: place)
    }

    @Test func neverBegunAndUndone() async {
        await device.load()
        await finish.markFinished(book("s1"))
        #expect(finish.marked?.title == "Title s1" && finish.marked?.isFinished == true)
        #expect(library.finished == ["s1"] && library.progress["s1"]?.isFinished == true && !isInProgress("s1"))
        await finish.settled()
        #expect(isFinished("s1") && server.time(in: "s1") == 0)
        await finish.undo()
        #expect(finish.marked == nil && library.finished.isEmpty && !isInProgress("s1"))
        await finish.settled()
        #expect(!isFinished("s1") && server.time(in: "s1") == 0)
        #expect(server.localsSent == 0)
        expectOnlyMarks()
        await device.load()
        library.filter = .notStarted
        #expect(library.shown.contains { $0.id == "s1" } && !isInProgress("s1"))
        #expect(!phone.playback.hasBeenStarted("s1"))
    }

    @Test func halfWayAndUndone() async {
        server.set(300, in: "s1")
        await device.load()
        #expect(isInProgress("s1"))
        clock.advance(60)
        await finish.markFinished(book("s1"))
        #expect(!isInProgress("s1") && library.progress["s1"]?.isFinished == true)
        await finish.settled()
        #expect(isFinished("s1") && server.time(in: "s1") == 300)
        clock.advance(4)
        await finish.undo()
        #expect(isInProgress("s1") && library.progress["s1"]?.currentTime == 300)
        await finish.settled()
        #expect(!isFinished("s1") && server.time(in: "s1") == 300)
        expectOnlyMarks()
        await device.load()
        #expect(isInProgress("s1") && library.progress["s1"]?.currentTime == 300)
    }

    @Test func finishedAlreadyIsMarkedNotFinishedAndUndone() async {
        server.set(600, in: "s1", finished: true)
        let date = server.row("s1")?.finishedAt
        await device.load()
        #expect(library.finished == ["s1"] && date != nil)
        clock.advance(86_400)
        await finish.markNotFinished(book("s1"))
        #expect(finish.marked?.isFinished == false && library.finished.isEmpty && !isInProgress("s1"))
        await finish.settled()
        #expect(!isFinished("s1") && server.time(in: "s1") == 0)
        await finish.undo()
        #expect(library.finished == ["s1"])
        await finish.settled()
        // On the day it was finished, not today.
        #expect(isFinished("s1") && server.row("s1")?.finishedAt == date)
        #expect(phone.store.place(of: "s1")?.isFinished == true && server.localsSent == 0)
        expectOnlyMarks()
    }

    /// Without the notice's Undo, the mark comes off as the server does it: at the beginning.
    @Test func markedAndLaterNotFinished() async {
        server.set(300, in: "s1")
        await device.load()
        await finish.markFinished(book("s1"))
        await finish.settled()
        finish.forget()
        clock.advance(3600)
        await finish.markNotFinished(book("s1"))
        await finish.settled()
        #expect(!isFinished("s1") && server.time(in: "s1") == 0 && library.progress["s1"]?.currentTime == 0)
        expectOnlyMarks()
    }

    @Test(arguments: [nil, 300.0]) func markedWithoutAConnectionAndSentLater(place: Double?) async {
        if let place { server.set(place, in: "s1") }
        await device.load()
        server.signal = false
        await finish.markFinished(book("s1"))
        await finish.settled()
        #expect(library.finished == ["s1"] && !isFinished("s1"))
        #expect(phone.store.place(of: "s1")?.isFinished == true)
        await phone.relaunch()
        clock.advance(3600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(isFinished("s1") && server.time(in: "s1") == place ?? 0)
        expectOnlyMarks()
    }

    @Test(arguments: [nil, 300.0], [false, true]) func undoneWithoutAConnection(place: Double?, isMarkedThere: Bool) async {
        if let place { server.set(place, in: "s1") }
        await device.load()
        server.signal = isMarkedThere
        await finish.markFinished(book("s1"))
        await finish.settled()
        server.signal = false
        await finish.undo()
        await finish.settled()
        #expect(library.finished.isEmpty && isInProgress("s1") == (place != nil))
        await phone.relaunch()
        clock.advance(3600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(!isFinished("s1") && server.time(in: "s1") ?? 0 == place ?? 0)
        // A server that never heard of the mark hears of nothing.
        if !isMarkedThere { #expect((server.row("s1") == nil) == (place == nil) && server.localsSent == 0) }
        expectOnlyMarks()
        await device.load()
        #expect(isInProgress("s1") == (place != nil) && library.finished.isEmpty)
    }

    @Test(arguments: [false, true]) func notFinishedWithoutAConnection(isUndone: Bool) async {
        server.set(600, in: "s1", finished: true)
        let date = server.row("s1")?.finishedAt
        await device.load()
        server.signal = false
        await finish.markNotFinished(book("s1"))
        if isUndone { await finish.undo() }
        await finish.settled()
        #expect(library.finished.isEmpty == !isUndone)
        await phone.relaunch()
        clock.advance(3600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(isFinished("s1") == isUndone && server.time(in: "s1") == (isUndone ? 600 : 0))
        if isUndone { #expect(server.row("s1")?.finishedAt == date) }
        expectOnlyMarks()
    }

    /// The server never heard of the mark, so it has the book where it was.
    @Test func markedAndNotFinishedBothWithoutAConnection() async {
        server.set(300, in: "s1")
        await device.load()
        server.signal = false
        await finish.markFinished(book("s1"))
        finish.forget()
        await finish.markNotFinished(book("s1"))
        await finish.settled()
        #expect(library.progress["s1"]?.currentTime == 300)
        clock.advance(3600)
        server.signal = true
        await phone.comesToTheFront()
        #expect(!isFinished("s1") && server.time(in: "s1") == 300)
        expectOnlyMarks()
    }

    @Test(arguments: [nil, 300.0]) func bothTapsAtOnce(place: Double?) async {
        if let place { server.set(place, in: "s1") }
        await device.load()
        server.slow = [.mark]
        await finish.markFinished(book("s1"))
        await finish.undo()
        server.slow = []
        await finish.settled()
        #expect(!isFinished("s1") && server.time(in: "s1") ?? 0 == place ?? 0)
        expectOnlyMarks()
    }

    /// The server took the mark off, and with it the place, and its answer got lost.
    @Test func theConnectionGoesInTheMiddleOfTheUndo() async {
        server.set(300, in: "s1")
        await device.load()
        await finish.markFinished(book("s1"))
        await finish.settled()
        server.answersLost = [.mark]
        await finish.undo()
        await finish.settled()
        server.answersLost = []
        #expect(server.time(in: "s1") == 0)
        clock.advance(3600)
        await phone.comesToTheFront()
        #expect(!isFinished("s1") && server.time(in: "s1") == 300)
        expectOnlyMarks()
    }

    /// Marked and undone once more before the place of the first undo got through.
    @Test func undoneTwiceWithTheConnectionGoneBetween() async {
        server.set(300, in: "s1")
        await device.load()
        await finish.markFinished(book("s1"))
        await finish.settled()
        server.answersLost = [.mark]
        await finish.undo()
        await finish.settled()
        server.answersLost = []
        #expect(server.time(in: "s1") == 0)
        await finish.markFinished(book("s1"))
        await finish.settled()
        #expect(isFinished("s1"))
        await finish.undo()
        await finish.settled()
        #expect(!isFinished("s1") && server.time(in: "s1") == 300 && library.progress["s1"]?.currentTime == 300)
        expectOnlyMarks()
    }

    /// Another device got further than this one knew when the book was marked here.
    @Test(arguments: [nil, 100.0]) func undoKeepsAPlaceNotKnownHere(place: Double?) async {
        if let place { server.set(place, in: "s1") }
        await device.load()
        clock.advance(600)
        server.set(400, in: "s1")
        clock.advance(60)
        await finish.markFinished(book("s1"))
        await finish.settled()
        clock.advance(4)
        await finish.undo()
        await finish.settled()
        #expect(!isFinished("s1") && server.time(in: "s1") == 400)
        expectOnlyMarks()
    }

    /// Begun on another device while this one had no connection.
    @Test func aBookBegunElsewhereMeanwhileStaysWhereItIs() async {
        await device.load()
        server.signal = false
        await finish.markFinished(book("s1"))
        await finish.undo()
        await finish.settled()
        server.set(200, in: "s1")
        server.signal = true
        clock.advance(3600)
        await phone.comesToTheFront()
        #expect(!isFinished("s1") && server.time(in: "s1") == 200)
        expectOnlyMarks()
    }

    @Test func anotherBookPlaysOnMeanwhile() async {
        server.set(300, in: "p1")
        await device.load()
        await device.here.play("s2")
        await phone.hear(100)
        await finish.markFinished(book("p1"))
        await finish.settled()
        #expect(isFinished("p1") && device.here.playing == "s2" && phone.engine.playing && device.here.player.elapsed == 100)
        await phone.hear(30)
        await finish.undo()
        await finish.settled()
        await phone.hear(20)
        await device.here.player.pause()
        #expect(device.here.playing == "s2" && server.time(in: "s2") == 150 && server.time(in: "p1") == 300 && !isFinished("p1"))
        #expect(server.listened == 150 && server.playsOpened == ["s2"])
        #expect(device.here.player.history?.lines.contains { $0.kind == .finished } != true)
    }

    /// The book in the player stops, as from the player's own menu.
    @Test func theBookThatPlaysStops() async {
        await device.load()
        await device.here.play("s2")
        await phone.hear(100)
        await finish.markFinished(book("s2"))
        #expect(device.here.player.session == nil && !phone.engine.playing && finish.marked?.place == 100)
        await finish.settled()
        #expect(isFinished("s2") && server.time(in: "s2") == 100)
        await finish.undo()
        await finish.settled()
        #expect(!isFinished("s2") && server.time(in: "s2") == 100 && server.listened == 100)
    }

    /// It is heard again already: neither the place nor the mark is touched.
    @Test func undoWhenItAlreadyPlays() async {
        server.set(600, in: "s1", finished: true)
        await device.load()
        await finish.markNotFinished(book("s1"))
        await finish.settled()
        await device.here.play("s1")
        await phone.hear(30)
        await finish.undo()
        #expect(finish.marked == nil && device.here.player.elapsed == 30 && device.here.player.isPlaying)
        await device.here.player.pause()
        #expect(!isFinished("s1") && server.time(in: "s1") == 30)
    }

    /// The rest of the series follows at once. A pick stays, as it does when it was finished before it was picked.
    @Test func upNextFollows() async {
        await device.load()
        await device.here.play("s2")
        await device.here.player.pause()
        await device.here.upNext.add(["p1"])
        #expect(device.here.list == ["p1", "s3", "s4", "s5", "s6"])
        await finish.markFinished(book("s3"))
        #expect(device.here.list == ["p1", "s4", "s5", "s6"])
        await finish.undo()
        #expect(device.here.list == ["p1", "s3", "s4", "s5", "s6"])
        await finish.markFinished(book("p1"))
        await finish.settled()
        #expect(device.here.picked == ["p1"])
    }

    /// Remove When Finished takes the download, and not while Undo is there.
    @Test func aDownloadWaitsForTheTimeOfUndo() async throws {
        await device.load()
        try await device.download("p1")
        try await device.arrive("p1")
        await finish.markFinished(book("p1"))
        await finish.settled()
        device.ahead.check()
        await device.ahead.settled()
        #expect(device.there == ["p1"])
        finish.forget()
        device.ahead.check()
        await device.ahead.settled()
        #expect(device.there.isEmpty)
    }

    /// Places written down before Unfold kept the date a book was finished.
    @Test func theDateIsLearnedForAPlaceThatHadNone() {
        let store = phone.store.listening
        store.note(["s1": KnownPlace(time: 600, updatedAt: 5, isFinished: true)])
        store.note(["s1": KnownPlace(time: 600, updatedAt: 5, isFinished: true, finishedAt: 4)])
        #expect(store.serverPlace(of: "s1")?.finishedAt == 4)
        store.note(["s1": KnownPlace(time: 0, updatedAt: 4, isFinished: false)])
        #expect(store.serverPlace(of: "s1")?.isFinished == true)
    }

    private var clock: TestClock { device.clock }
}
