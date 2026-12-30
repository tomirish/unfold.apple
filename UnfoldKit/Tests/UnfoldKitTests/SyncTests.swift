import Foundation
import Testing
@testable import UnfoldKit

/// The sign on the Library that says whether the server has everything, and the retry behind it. What the server
/// counted (`listened`) must always come out as what was heard: nothing lost, nothing twice.
@MainActor
struct SyncTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone

    init() {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.addBook("other", tracks: [72000])
        phone = Phone(server, clock)
    }

    private func model(moment: Duration = .milliseconds(1)) async -> SyncModel {
        let model = SyncModel(playback: phone.playback, moment: moment)
        await model.refresh()
        return model
    }

    /// The minutes until the next retry pass, a second at a time as the app counts them.
    private func waitForRetry(_ model: SyncModel) async {
        await model.refresh()
        for _ in 0..<SyncModel.retryEvery {
            clock.advance(1)
            model.tick()
        }
        await model.settled()
        await model.refresh()
    }

    private func hearWithNoServer(_ seconds: Int, of book: String = "book") async throws {
        server.signal = false
        if phone.store.book(book) == nil { try phone.download(book) }
        await phone.player.play(book)
        await phone.hear(seconds)
        await phone.player.stop()
    }

    // MARK: What waits

    @Test func nothingWaitsWhileABookPlaysAndTheServerAnswers() async {
        let model = await model()
        await phone.player.play("book")
        for _ in 0..<65 {
            await phone.hearOn(1)
            let now = await phone.playback.report()
            #expect(now.waiting.isEmpty && !now.isSending)
        }
        await phone.player.stop()
        await model.refresh()
        #expect(model.state(isServerAway: false) == .allThere && server.listened == 65)
        #expect(model.lastSynced == clock.date)
    }

    @Test func listeningWaitsOnceASendFailedAndNoLongerOnceOneGotThrough() async {
        let model = await model()
        await phone.player.play("book")
        await phone.hear(15)
        server.signal = false
        await phone.hear(14)
        await model.refresh()
        #expect(model.waiting.isEmpty)
        await phone.hear(31)
        await model.refresh()
        #expect(model.waiting == [UnsentBook(id: "book", title: "Three Parts", seconds: 45)])
        #expect(model.state(isServerAway: true) == .waiting)
        server.signal = true
        await phone.hear(15)
        // The next 15 seconds are on their way again, and don't wait.
        phone.player.seek(to: 500)
        await phone.playback.record(phone.player.session!, at: 500, heard: 3)
        await model.refresh()
        #expect(model.waiting.isEmpty && model.state(isServerAway: false) == .allThere)
    }

    @Test func eachBookIsAddedUpAndTheLastHeardComesFirst() async throws {
        try await hearWithNoServer(60)
        clock.advance(100)
        try await hearWithNoServer(120, of: "other")
        clock.advance(100)
        try await hearWithNoServer(300)
        let model = await model()
        #expect(model.waiting.map(\.id) == ["book", "other"] && model.waiting.map(\.seconds) == [360, 120])
        #expect(model.secondsWaiting == 480)
    }

    @Test func whatWaitedStillWaitsAfterUnfoldWasClosed() async throws {
        server.set(1000, in: "book")
        await phone.player.play("book")
        await phone.hear(15)
        let synced = clock.date
        await phone.player.stop()
        try await hearWithNoServer(60)
        clock.advance(600)
        await phone.relaunch()
        let model = await model()
        #expect(model.waiting.map(\.seconds) == [60] && model.lastSynced == synced)
    }

    /// Finished with no connection: no minutes, and still something the server doesn't know.
    @Test func aFinishWaitsToo() async throws {
        await phone.player.play("book")
        await phone.hear(15)
        let finish = FinishModel(player: phone.player, playback: phone.playback)
        server.signal = false
        await finish.markFinished()
        await finish.settled()
        let model = await model()
        #expect(model.waiting.map(\.seconds) == [0] && model.state(isServerAway: false) == .waiting)
        await waitForRetry(model)
        server.signal = true
        await waitForRetry(model)
        #expect(server.row("book")?.isFinished == true && model.waiting.isEmpty)
    }

    /// The server told every place: that is a sync too, but only with nothing left here.
    @Test func hearingFromTheServerIsASyncOnlyWithNothingWaiting() async throws {
        let model = await model()
        #expect(model.lastSynced == nil)
        await phone.playback.heardFromServer()
        await model.refresh()
        let first = clock.date
        #expect(model.lastSynced == first)
        try await hearWithNoServer(60)
        server.signal = true
        await phone.playback.heardFromServer()
        await model.refresh()
        #expect(model.lastSynced == first)
    }

    // MARK: Which state

    @Test func waitingComesBeforeNoServer() async throws {
        let model = await model()
        #expect(model.state(isServerAway: false) == .allThere && model.state(isServerAway: true) == .noServer)
        try await hearWithNoServer(60)
        await model.refresh()
        #expect(model.state(isServerAway: true) == .waiting)
    }

    @Test(arguments: [false, true]) func sendingShowsOnlyWhenItTakesLongerThanAMoment(isSlow: Bool) async throws {
        try await hearWithNoServer(60)
        let model = await model(moment: isSlow ? .milliseconds(1) : .seconds(3600))
        server.signal = true
        server.placesToTell = 0
        let sending = Task { await phone.comesToTheFront() }
        let asked = server.questions
        for _ in 0..<1000 where server.questions == asked { try await Task.sleep(for: .milliseconds(5)) }
        await model.refresh()
        if isSlow { for _ in 0..<1000 where model.state(isServerAway: false) != .sending { try await Task.sleep(for: .milliseconds(5)) } }
        #expect(model.state(isServerAway: false) == (isSlow ? .sending : .waiting))
        server.placesToTell = nil
        await sending.value
        await model.refresh()
        #expect(model.state(isServerAway: false) == .allThere && server.listened == 60)
    }

    // MARK: The word for it

    /// The library loaded before the connection went: only the sending knows that the server is away.
    @Test func whatWaitsIsOfflineOnlyWhileTheServerDoesNotAnswer() async throws {
        try await hearWithNoServer(60)
        let model = await model()
        func sign(isServerAway: Bool = false, isSignInNeeded: Bool = false) -> SyncModel.Sign {
            model.sign(isServerAway: isServerAway, isSignInNeeded: isSignInNeeded)
        }
        #expect(sign() == .offline && sign(isSignInNeeded: true) == .waiting)
        server.signal = true
        for (error, expected) in [(ABSError.signedOut, SyncModel.Sign.waiting), (.server(502), .offline), (.server(429), .waiting), (.offline, .offline)] {
            server.failLocal(with: error)
            await model.tryAgain()
            await model.refresh()
            #expect(sign() == expected, "\(error)")
        }
        server.failLocal(with: nil)
        await model.tryAgain()
        await model.refresh()
        #expect(sign() == .allThere && sign(isServerAway: true) == .offline)
    }

    /// Follows these from the start, each from its second on, and answers what was shown when, as an app that
    /// comes back when it is told to.
    private func shown(_ signs: [(at: Double, SyncModel.Sign)], until end: Double) -> [String] {
        let start = ContinuousClock.now
        var steady = SteadySign(), seen: [String] = []
        for (i, one) in signs.enumerated() {
            let next = i + 1 < signs.count ? signs[i + 1].at : end
            var time = one.at
            while time < next {
                let before = steady.shown, wait = steady.follow(one.1, at: start + .milliseconds(Int64((time * 1000).rounded())))
                if steady.shown != before { seen.append("\(steady.shown) \(time)") }
                guard let wait else { break }
                time += wait / .seconds(1)
            }
        }
        return seen
    }

    @Test func aShortRoundOrAPassingGapShowsNothing() {
        #expect(shown([(0, .syncing), (0.4, .allThere)], until: 10) == [])
        #expect(shown([(0, .offline), (2.9, .allThere)], until: 10) == [])
        #expect(shown([(0, .offline), (2, .syncing), (2.4, .offline), (5, .allThere)], until: 10) == [])
    }

    /// The first second of a round is `SyncModel`'s.
    @Test func syncingStaysLongEnoughToBeRead() {
        #expect(shown([(0, .syncing), (0.6, .allThere)], until: 10) == ["syncing 0.5", "allThere 1.5"])
        #expect(shown([(0, .syncing), (5, .allThere)], until: 10) == ["syncing 0.5", "allThere 5.0"])
        // A round that failed says so at once.
        #expect(shown([(0, .syncing), (0.6, .offline)], until: 10) == ["syncing 0.5", "offline 1.5"])
    }

    @Test func offlineComesAfterAFewSecondsAndStaysThroughAShortRound() {
        #expect(shown([(0, .offline), (10, .syncing), (10.4, .offline), (20, .allThere)], until: 30) == ["offline 3.0", "allThere 20.0"])
        #expect(shown([(0, .refused), (5, .allThere)], until: 10) == ["refused 0.0", "allThere 5.0"])
    }

    // MARK: Trying again

    @Test func aRetryBringsWhatWaitedWhenOnlyTheServerWasAway() async throws {
        try await hearWithNoServer(60)
        let model = await model()
        var sent = 0
        model.onSent = { sent += 1 }
        await waitForRetry(model)
        #expect(model.waiting.map(\.seconds) == [60] && sent == 0)
        server.signal = true
        await waitForRetry(model)
        #expect(server.time(in: "book") == 60 && server.listened == 60 && sent == 1)
        #expect(model.state(isServerAway: false) == .allThere && model.lastSynced == clock.date)
    }

    @Test func nothingIsAskedWhenNothingWaits() async {
        await phone.player.play("book")
        await phone.hear(60)
        await phone.player.stop()
        let model = await model(), asked = server.questions, synced = server.booksSynced.count
        for _ in 0..<5 { await waitForRetry(model) }
        #expect(server.questions == asked && server.booksSynced.count == synced && server.listened == 60)
    }

    /// A paused book, whose own sends come only with the next Play.
    @Test(arguments: [false, true]) func aRetryAndTheBookGoingOnCountOnce(isDownloaded: Bool) async throws {
        if isDownloaded { try phone.download("book") }
        await phone.player.play("book")
        await phone.hear(20)
        server.signal = false
        await phone.hear(25)
        await phone.player.pause()
        let model = await model()
        #expect(model.waiting.map(\.seconds) == [30])
        server.signal = true
        await waitForRetry(model)
        #expect(server.listened == 45 && server.time(in: "book") == 45)
        await phone.player.resume()
        await phone.hear(20)
        await phone.player.stop()
        #expect(server.listened == 65 && server.time(in: "book") == 65 && phone.store.listening.records().isEmpty)
    }

    /// Retries come at every second of a book that plays, with the server coming and going.
    @Test(arguments: 0..<8) func retriesWhileABookPlaysCountEverythingOnce(offset: Int) async throws {
        try phone.download("book")
        await phone.player.play("book")
        for second in 0..<240 {
            server.signal = (second + offset) / 20 % 2 == 0
            await phone.hearOn(1)
            if (second + offset) % 8 == 0 {
                async let one = phone.playback.sendPending(isRetry: true)
                async let two = phone.playback.sendPending()
                _ = await (one, two)
            }
        }
        server.signal = true
        await phone.player.stop()
        await phone.comesToTheFront()
        #expect(server.listened == 240 && server.time(in: "book") == 240)
        #expect(phone.store.listening.records().isEmpty)
    }

    /// The server has it, and its answer got lost, with the book playing. The next 15 seconds, or the close,
    /// must not bring it a second time.
    @Test(arguments: [0, 20], [false, true]) func aRetryWhoseAnswerIsLostIsNotCountedTwice(heardAfter: Int, isRefusedNext: Bool) async {
        await phone.player.play("book")
        await phone.hear(15)
        server.signal = false
        await phone.hear(30)
        server.signal = true
        server.answersLost = [.local]
        await phone.playback.sendPending(isRetry: true)
        #expect(server.listened == 45 && phone.store.listening.records().map(\.unsent) == [30])
        server.answersLost = []
        if isRefusedNext {
            server.refuseLocal("book", with: 500)
            await phone.comesToTheFront()
            server.refuseLocal("book", with: nil)
        }
        await phone.hear(heardAfter)
        await phone.player.stop()
        await phone.comesToTheFront()
        #expect(server.listened == Double(45 + heardAfter) && server.time(in: "book") == Double(45 + heardAfter))
        #expect(phone.store.listening.records().isEmpty)
    }

    /// The connection goes in the middle: the first book is through, the second is not.
    @Test func whatFailedHalfwayGoesLater() async throws {
        try await hearWithNoServer(60)
        clock.advance(100)
        try await hearWithNoServer(120, of: "other")
        let model = await model()
        server.signal = true
        server.refuseLocal("other", with: 502)
        await waitForRetry(model)
        #expect(server.listened == 60 && model.waiting.map(\.id) == ["other"])
        server.refuseLocal("other", with: nil)
        await waitForRetry(model)
        #expect(server.listened == 180 && model.state(isServerAway: false) == .allThere)
    }

    @Test func twoRetriesAtOnceSendARecordOnce() async throws {
        try await hearWithNoServer(60)
        server.signal = true
        async let one = phone.playback.sendPending(isRetry: true)
        async let two = phone.playback.sendPending(isRetry: true)
        let sent = await one + two
        #expect(sent == 1 && server.listened == 60)
    }

    /// 401 and a refused refresh: `signedOut`. It waits, it is no refusal, and it goes after signing in.
    @Test func listeningWaitsForANewSignIn() async throws {
        try await hearWithNoServer(60)
        let model = await model()
        server.signal = true
        server.failLocal(with: .signedOut)
        for _ in 0..<5 { await waitForRetry(model) }
        #expect(model.state(isServerAway: false) == .waiting && model.refused.isEmpty)
        server.failLocal(with: nil)
        await model.tryAgain()
        await model.refresh()
        #expect(server.listened == 60 && model.state(isServerAway: false) == .allThere)
    }

    // MARK: What the server refuses

    /// A server that says no for a quarter of an hour, a database held up for a backup, must not be asked
    /// three times by itself: the book would then be put off for a day.
    @Test func retriesNeverPutABookOffForADay() async throws {
        try await hearWithNoServer(60)
        let model = await model()
        server.signal = true
        server.refuseLocal("book", with: 500)
        for _ in 0..<5 { await waitForRetry(model) }
        #expect(server.localsRefused.count == 1 && model.state(isServerAway: false) == .waiting)
        server.refuseLocal("book", with: nil)
        await phone.comesToTheFront()
        #expect(server.listened == 60)
    }

    @Test func aBookTheServerRefusesIsNamedAndNoLongerWaits() async throws {
        try await hearWithNoServer(60)
        clock.advance(100)
        try await hearWithNoServer(120, of: "other")
        server.signal = true
        server.refuseLocal("book", with: 403)
        for _ in 0..<3 { await phone.comesToTheFront() }
        let model = await model()
        #expect(model.waiting.isEmpty && model.refused == [UnsentBook(id: "book", title: "Three Parts", seconds: 60)])
        #expect(model.state(isServerAway: false) == .refused && model.state(isServerAway: true) == .noServer)
        let asked = server.localsRefused.count
        await waitForRetry(model)
        #expect(server.localsRefused.count == asked && server.listened == 120)
    }
}
