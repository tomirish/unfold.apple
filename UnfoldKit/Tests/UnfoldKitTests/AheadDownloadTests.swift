import Foundation
import Testing
@testable import UnfoldKit

/// A phone whose books up next come down by themselves. The files arrive when the test says so.
@MainActor
final class DownloadingPhone {
    let clock = TestClock()
    let server: FakeServer
    let shelves: FakeShelves
    let here: ListeningPhone
    let fetcher = FakeFileFetcher()
    let defaults = UserDefaults(suiteName: "unfold-ahead-\(UUID().uuidString)")!
    let net: FakeTransport
    let rights = Rights()
    private(set) var downloads: DownloadsModel
    private(set) var ahead: AheadDownloads!
    var room: Int64 = 100_000_000_000
    var store: DownloadStore { here.phone.store }

    final class Rights: @unchecked Sendable {
        var mayDownload = true
        /// Books the server has no page for.
        var lost: Set<String> = []
    }

    /// Five books of a series, ten minutes and 1 GB each, and a book outside it.
    init(_ setting: DownloadsAhead = .two) {
        server = FakeServer(clock)
        shelves = FakeShelves(server)
        here = ListeningPhone(shelves, server, clock)
        let rights = rights, server = server
        net = FakeTransport { request in
            guard server.signal else { throw ABSError.offline }
            if request.path == "/api/me" {
                return HTTPResponse(status: 200, body: Data(#"{"permissions":{"download":\#(rights.mayDownload)}}"#.utf8))
            }
            let id = request.url?.lastPathComponent ?? ""
            if rights.lost.contains(id) || request.path.hasSuffix("/cover") { return HTTPResponse(status: 404, body: Data()) }
            let progress = server.row(id).map { #","userMediaProgress":{"currentTime":\#($0.time),"isFinished":\#($0.isFinished)}"# } ?? ""
            let tracks = server.tracks(of: id).map {
                #"{"index":\#($0.index),"duration":\#($0.duration),"mimeType":"audio/mpeg","contentUrl":"/api/items/\#(id)/file/\#($0.index)"}"#
            }.joined(separator: ",")
            return HTTPResponse(status: 200, body: Data(#"{"id":"\#(id)","media":{"metadata":{"title":"\#(id)"},"duration":600,"size":1000000000,"tracks":[\#(tracks)]}\#(progress)}"#.utf8))
        }
        downloads = DownloadsModel(store: here.phone.store, fetcher: fetcher, retryAfter: .zero)
        defaults.set(setting.rawValue, forKey: AheadDownloads.aheadKey)
        for number in 1...6 { shelves.addBook("s\(number)", series: [("saga", "\(number)")], tracks: [600]) }
        for id in ["p1", "p2"] { shelves.addBook(id, tracks: [600]) }
        connect()
    }

    private var client: ABSClient {
        ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net), transport: net)
    }

    private func connect() {
        let ahead = AheadDownloads(upNext: here.upNext, library: here.library, downloads: downloads, store: store, client: client,
                                   defaults: defaults, room: { [unowned self] in room })
        self.ahead = ahead
        here.player.playOn(with: here.upNext, downloads: ahead, library: here.library)
    }

    func relaunch() async {
        await here.relaunch()
        downloads = DownloadsModel(store: store, fetcher: fetcher, retryAfter: .zero)
        connect()
        await downloads.resume(with: client)
        await load()
    }

    func load() async {
        await here.load()
        ahead.check()
        await ahead.settled()
    }

    /// Plays a book and hears so many seconds of it.
    func play(_ id: String, for seconds: Int = 310) async {
        await here.play(id)
        await here.phone.hear(seconds)
        await here.player.pause()
        await ahead.settled()
    }

    func arrive(_ id: String) async throws {
        for file in try #require(store.plan(id)).files {
            try Data("audio".utf8).write(to: store.fileURL(for: id, name: file.name))
            downloads.fileFinished(bookID: id, fileName: file.name)
        }
        await ahead.settled()
    }

    func download(_ id: String) async throws {
        await downloads.download(try await client.book(id), client: client)
        await ahead.settled()
    }

    func end() async {
        await here.player.resume()
        await here.hearTheEnd()
        await here.phone.callsEnd()
        ahead.check()
        await ahead.settled()
    }

    /// The books on their way, in the order they were asked for.
    var coming: [String] { downloads.coming.map(\.id).filter { if case .downloading = downloads.state(of: $0) { true } else { false } } }
    /// The same without the book being heard.
    var next: [String] { coming.filter { $0 != here.upNext.current } }
    var there: Set<String> { Set(downloads.downloaded.map(\.id)) }
}

@MainActor
struct AheadDownloadTests {
    @Test func theNextTwoComeAndAreToppedUp() async throws {
        let phone = DownloadingPhone()
        #expect(phone.ahead.ahead == .two && !phone.ahead.usesMobileData && phone.ahead.removesFinished)
        await phone.load()
        await phone.play("s2")
        // The later ones only, in order.
        #expect(phone.next == ["s3", "s4"])
        try await phone.arrive("s3")
        try await phone.arrive("s4")
        #expect(phone.next.isEmpty && phone.there == ["s3", "s4"])
        await phone.end()
        #expect(phone.here.playing == "s3")
        await phone.here.phone.hear(310)
        await phone.ahead.settled()
        #expect(phone.next == ["s5"])
    }

    @Test(arguments: [(DownloadsAhead.off, 0), (.one, 1), (.three, 3), (.five, 4), (.all, 4)])
    func asManyComeAsAskedFor(setting: DownloadsAhead, count: Int) async {
        let phone = DownloadingPhone(setting)
        await phone.load()
        await phone.play("s2")
        #expect(phone.next == Array(["s3", "s4", "s5", "s6"].prefix(count)))
    }

    @Test func aBookTriedForTwoMinutesChangesNothing() async throws {
        let phone = DownloadingPhone(.all)
        for number in 1...3 { phone.shelves.addBook("t\(number)", series: [("other", "\(number)")], tracks: [6000]) }
        await phone.load()
        await phone.play("s4")
        #expect(phone.next == ["s5", "s6"])
        try await phone.arrive("s5")
        await phone.play("t1", for: 120)
        #expect(phone.here.list == ["t2", "t3"] && phone.next == ["s4", "s6"])
        // Five minutes in, it is what the listener is hearing. What is here already stays.
        await phone.here.player.resume()
        await phone.here.phone.hear(200)
        await phone.ahead.settled()
        #expect(phone.next == ["t2", "t3"] && phone.there == ["s5"])
    }

    @Test func finishedBooksDoNotCome() async {
        let phone = DownloadingPhone()
        phone.server.set(600, in: "s3", finished: true)
        await phone.load()
        await phone.play("s2")
        #expect(phone.next == ["s4", "s5"])
    }

    @Test func picksComeFirstAndAChangedListIsFollowed() async {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("s1")
        await phone.here.upNext.add(["p1"])
        await phone.ahead.settled()
        // The pick is next now. One that lies beyond the two and hasn't begun gives way.
        #expect(phone.next == ["s2", "p1"])
        phone.downloads.fileProgress(bookID: "s2", fileName: "track-1.mp3", fraction: 0.5)
        await phone.here.upNext.add(["p2"])
        await phone.ahead.settled()
        #expect(phone.next == ["s2", "p1", "p2"])
        await phone.here.upNext.remove(["p2"])
        await phone.ahead.settled()
        #expect(phone.next == ["s2", "p1"])
    }

    // MARK: The book that is playing

    @Test func theStartedBookComesFirstByTheSameSettings() async throws {
        let phone = DownloadingPhone(.one)
        await phone.load()
        await phone.play("s2", for: 120)
        #expect(phone.coming.isEmpty)
        await phone.here.player.resume()
        await phone.here.phone.hear(200)
        await phone.ahead.settled()
        #expect(phone.coming == ["s2", "s3"])
        #expect(await phone.fetcher.started.first?.network == .notMobile)
        #expect(await phone.fetcher.firsts == ["s2"])
    }

    @Test func aStartedBookOutsideAnySeriesComesToo() async {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("p1")
        #expect(phone.coming == ["p1"])
    }

    @Test func theStartedBookTakenBackDoesNotComeAgain() async {
        let phone = DownloadingPhone(.one)
        await phone.load()
        await phone.play("s1")
        await phone.downloads.cancel("s1")
        await phone.ahead.settled()
        await phone.here.player.resume()
        await phone.here.phone.hear(60)
        await phone.load()
        #expect(phone.coming == ["s2"])
    }

    @Test func offStopsTheStartedBookToo() async {
        let phone = DownloadingPhone(.one)
        await phone.load()
        await phone.play("s1")
        phone.downloads.fileProgress(bookID: "s1", fileName: "track-1.mp3", fraction: 0.5)
        phone.ahead.ahead = .off
        await phone.ahead.settled()
        #expect(phone.coming.isEmpty)
    }

    /// It would come only to be removed.
    @Test func aBookHeardToItsEndStopsComing() async {
        let phone = DownloadingPhone(.one)
        await phone.load()
        await phone.play("s1")
        phone.downloads.fileProgress(bookID: "s1", fileName: "track-1.mp3", fraction: 0.5)
        await phone.end()
        #expect(phone.here.playing == "s2" && phone.coming == ["s2"])
    }

    /// 40 books of 1 GB on a phone with 20 GB to spare.
    @Test func allOfALongSeriesLeavesRoom() async throws {
        let phone = DownloadingPhone(.all)
        for number in 1...40 { phone.shelves.addBook("t\(number)", series: [("long", "\(number)")], tracks: Array(repeating: 60, count: 10)) }
        await phone.load()
        phone.room = AheadDownloads.roomToLeave + 15_000_000_000
        await phone.play("t1")
        #expect(phone.coming.count == 10)
        while let next = phone.coming.first {
            #expect(phone.downloads.coming.reduce(0) { $0 + $1.files.count } <= AheadDownloads.mostFiles)
            phone.room -= 1_000_000_000
            try await phone.arrive(next)
        }
        #expect(phone.there.count == 15 && phone.room == AheadDownloads.roomToLeave && phone.ahead.needsRoom)
    }

    // MARK: Settings changed while books come down

    @Test func fromAllToTwoStopsWhatHasNotBegun() async throws {
        let phone = DownloadingPhone(.all)
        await phone.load()
        await phone.play("s1")
        #expect(phone.next == ["s2", "s3", "s4", "s5", "s6"])
        try await phone.arrive("s6")
        phone.downloads.fileProgress(bookID: "s2", fileName: "track-1.mp3", fraction: 0.4)
        phone.downloads.fileProgress(bookID: "s4", fileName: "track-1.mp3", fraction: 0.1)
        phone.ahead.ahead = .two
        await phone.ahead.settled()
        #expect(phone.next == ["s2", "s3", "s4"] && phone.there == ["s6"])
        #expect(await phone.fetcher.cancelled == ["s5"])
        // Stopped here and not by the listener, so it comes again when asked for.
        phone.ahead.ahead = .all
        await phone.ahead.settled()
        #expect(phone.next == ["s2", "s3", "s4", "s5"])
        phone.ahead.ahead = .off
        await phone.ahead.settled()
        #expect(phone.next.isEmpty && phone.there == ["s6"])
    }

    @Test func offLeavesTheListenersOwnDownloads() async throws {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("s1")
        try await phone.download("s6")
        try await phone.download("s3")
        phone.ahead.ahead = .off
        await phone.ahead.settled()
        #expect(phone.next == ["s6", "s3"] || phone.next == ["s3", "s6"])
    }

    @Test func mobileDataIsAskedForEachDownload() async throws {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("s1")
        try await phone.download("p1")
        #expect(await phone.fetcher.started.map(\.network) == [.notMobile, .notMobile, .notMobile, .any])
        // Switched while three are on their way: those are asked for anew, the listener's own is not.
        phone.ahead.usesMobileData = true
        await phone.ahead.settled()
        #expect(await phone.fetcher.started.dropFirst(4).map(\.network) == [.notLowData, .notLowData, .notLowData])
        phone.ahead.usesMobileData = false
        await phone.ahead.settled()
        #expect(await phone.fetcher.started.dropFirst(7).map(\.network) == [.notMobile, .notMobile, .notMobile])
        #expect(await phone.fetcher.cancelled.contains("p1") == false && phone.next.count == 3)
        // The same after Unfold was closed.
        await phone.relaunch()
        #expect(await Set(phone.fetcher.started.dropFirst(10).map { "\($0.bookID) \($0.network)" }) == ["s1 notMobile", "s2 notMobile", "s3 notMobile", "p1 any"])
    }

    @Test func withoutTheSeriesOnlyPicksComeDown() async {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("s1")
        await phone.here.upNext.add(["p1"])
        phone.here.upNext.continuesSeries = false
        await phone.ahead.settled()
        #expect(phone.next == ["p1"])
    }

    // MARK: Room, rights and failures

    @Test func aBookThatDoesNotFitWaitsForRoom() async throws {
        let phone = DownloadingPhone(.all)
        // Room for the book being heard and two more, beyond what is always left.
        phone.room = AheadDownloads.roomToLeave + 3_500_000_000
        await phone.load()
        await phone.play("s1")
        #expect(phone.next == ["s2", "s3"] && phone.ahead.needsRoom)
        #expect(phone.ahead.waitingReason?.contains("5 GB") == true)
        phone.room += 1_000_000_000
        phone.ahead.check()
        await phone.ahead.settled()
        #expect(phone.next == ["s2", "s3", "s4"] && phone.ahead.needsRoom)
        phone.room += 10_000_000_000
        phone.ahead.check()
        await phone.ahead.settled()
        #expect(phone.next.count == 5 && !phone.ahead.needsRoom && phone.ahead.waitingReason == nil)
    }

    @Test func anAccountThatMayNotDownloadIsNotTried() async {
        let phone = DownloadingPhone()
        phone.rights.mayDownload = false
        await phone.load()
        await phone.play("s1")
        #expect(phone.next.isEmpty && phone.ahead.isNotAllowed)
        #expect(phone.ahead.waitingReason?.contains("admin") == true)
        #expect(await phone.fetcher.started.isEmpty)
        phone.rights.mayDownload = true
        await phone.load()
        #expect(phone.next == ["s2", "s3"] && !phone.ahead.isNotAllowed)
    }

    @Test func oneThatFailsDoesNotHoldUpTheNext() async {
        let phone = DownloadingPhone(.three)
        phone.rights.lost = ["s2"]
        await phone.load()
        await phone.play("s1")
        #expect(phone.next == ["s3", "s4"])
        await phone.downloads.fileFailed(bookID: "s3", fileName: "track-1.mp3", problem: .server(404))
        await phone.ahead.settled()
        #expect(phone.next == ["s4"] && phone.downloads.state(of: "s3") != .none)
        phone.ahead.ahead = .five
        await phone.ahead.settled()
        #expect(phone.next == ["s4", "s5", "s6"])
    }

    @Test func aLongListIsHandedOverInParts() async throws {
        let phone = DownloadingPhone(.all)
        for number in 2...4 { phone.shelves.addBook("s\(number)", series: [("saga", "\(number)")], tracks: Array(repeating: 10, count: 60)) }
        await phone.load()
        await phone.play("s1")
        #expect(phone.next == ["s2", "s3"])
        try await phone.arrive("s2")
        #expect(phone.next == ["s3", "s4"])
    }

    @Test func withNoConnectionItWaitsAndGoesOnLater() async {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.here.play("s1")
        phone.server.signal = false
        await phone.here.phone.hear(310)
        await phone.ahead.settled()
        #expect(phone.next.isEmpty)
        phone.server.signal = true
        phone.ahead.check()
        await phone.ahead.settled()
        #expect(phone.next == ["s2", "s3"])
    }

    // MARK: Taken back, closed, signed out

    @Test func whatTheListenerTakesBackDoesNotComeAgain() async throws {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("s1")
        await phone.downloads.cancel("s2")
        await phone.ahead.settled()
        try await phone.arrive("s3")
        phone.downloads.delete("s3")
        await phone.ahead.settled()
        await phone.relaunch()
        #expect(phone.next.isEmpty && phone.there.isEmpty)
        // Until asked for again.
        try await phone.download("s3")
        #expect(phone.next == ["s3"])
    }

    @Test func aSeriesStartedAgainBringsBackWhatWasRemoved() async throws {
        let phone = DownloadingPhone()
        for number in 1...2 { phone.shelves.addBook("t\(number)", series: [("other", "\(number)")], tracks: [600]) }
        await phone.load()
        await phone.play("s1")
        await phone.downloads.cancel("s3")
        await phone.ahead.settled()
        // Going on in the series is no new start.
        await phone.play("s2")
        #expect(phone.next.contains("s4") && !phone.next.contains("s3"))
        // Another series, and back.
        await phone.play("t1")
        #expect(phone.next.contains("t2"))
        await phone.play("s2")
        #expect(phone.coming.contains("s3"))
        await phone.downloads.cancel("s3")
        await phone.ahead.settled()
        // Back to its first book.
        await phone.play("s1")
        #expect(phone.coming.contains("s3"))
    }

    @Test func aPausedBookStaysPausedAndGoesOn() async throws {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("s1")
        phone.downloads.fileProgress(bookID: "s2", fileName: "track-1.mp3", fraction: 0.5)
        await phone.downloads.pause("s2")
        #expect(phone.downloads.isPaused("s2") && phone.downloads.state(of: "s2") == .downloading(0.5))
        #expect(await phone.fetcher.held == ["s2"])
        // The held transfer ran out of time, and Unfold was closed: still paused.
        let asked = await phone.fetcher.started.count
        await phone.downloads.fileFailed(bookID: "s2", fileName: "track-1.mp3", problem: .stopped)
        await phone.relaunch()
        phone.ahead.usesMobileData = true
        await phone.ahead.settled()
        #expect(phone.downloads.isPaused("s2"))
        #expect(await phone.fetcher.started.dropFirst(asked).contains { $0.bookID == "s2" } == false)
        await phone.downloads.goOn("s2")
        #expect(!phone.downloads.isPaused("s2"))
        #expect(await phone.fetcher.held.isEmpty)
        #expect(await phone.fetcher.started.last?.bookID == "s2")
        try await phone.arrive("s2")
        #expect(phone.there == ["s2"])
    }

    @Test func theBookThatPlaysFirstIsAskedForFirst() async throws {
        let phone = DownloadingPhone(.three)
        await phone.load()
        await phone.play("s1")
        try await phone.arrive("s1")
        #expect(await phone.fetcher.firsts == ["s1", "s2"])
        await phone.here.upNext.add(["p1"])
        await phone.ahead.settled()
        #expect(await phone.fetcher.firsts == ["s1", "s2", "p1"])
        await phone.downloads.pause("p1")
        await phone.ahead.settled()
        #expect(await phone.fetcher.firsts.last == "s2")
        await phone.downloads.goOn("p1")
        await phone.ahead.settled()
        #expect(await phone.fetcher.firsts.last == "p1")
        try await phone.arrive("p1")
        #expect(await phone.fetcher.firsts.last == "s2")
        phone.ahead.ahead = .off
        await phone.ahead.settled()
        #expect(await phone.fetcher.firsts.last == .some(nil))
    }

    @Test func aSeriesHeardAgainComesDownOnceMore() async throws {
        let phone = DownloadingPhone(.one)
        for id in ["s1", "s2"] { phone.server.set(600, in: id, finished: true) }
        await phone.load()
        await phone.play("s1")
        #expect(phone.next == ["s2"])
        try await phone.arrive("s2")
        await phone.load()
        #expect(phone.there == ["s2"])
        // Heard to the end this time, it goes like any other.
        await phone.end()
        #expect(phone.here.playing == "s2")
        await phone.here.phone.hear(310)
        await phone.load()
        await phone.end()
        #expect(phone.here.playing == "s3" && !phone.there.contains("s2"))
    }

    @Test func aFailedOneCanBeTriedAgain() async throws {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("s1")
        await phone.downloads.fileFailed(bookID: "s2", fileName: "track-1.mp3", problem: .diskFull)
        #expect(phone.next == ["s3"] && phone.downloads.coming.map(\.id) == ["s1", "s2", "s3"])
        await phone.downloads.goOn("s2")
        #expect(phone.next == ["s2", "s3"])
    }

    @Test func whatWaitsIsShownAndCanBeStopped() async {
        let phone = DownloadingPhone(.three)
        phone.room = AheadDownloads.roomToLeave + 2_500_000_000
        await phone.load()
        #expect(phone.ahead.waiting.isEmpty)
        await phone.play("s1")
        #expect(phone.next == ["s2"] && phone.ahead.waiting.map(\.id) == ["s3", "s4"])
        phone.ahead.skip("s3")
        await phone.ahead.settled()
        #expect(phone.ahead.waiting.map(\.id) == ["s4"])
        phone.room *= 10
        phone.ahead.check()
        await phone.ahead.settled()
        #expect(phone.next == ["s2", "s4"] && phone.ahead.waiting.isEmpty)
    }

    @Test func aClosedUnfoldTakesUpWhatCameMeanwhile() async throws {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("s1")
        for file in try #require(phone.store.plan("s2")).files { try Data("audio".utf8).write(to: phone.store.fileURL(for: "s2", name: file.name)) }
        await phone.relaunch()
        #expect(phone.there == ["s2"] && phone.next == ["s3"])
        // Still one of its own, so a smaller number stops it.
        phone.ahead.ahead = .one
        await phone.ahead.settled()
        #expect(phone.next.isEmpty)
    }

    @Test func signingOutEndsIt() async {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("s1")
        phone.ahead.stop()
        await phone.downloads.cancelAll()
        phone.ahead.check()
        await phone.ahead.settled()
        #expect(phone.next.isEmpty)
        // The same person again: it goes on, as nothing was taken back.
        await phone.relaunch()
        #expect(phone.next == ["s2", "s3"])
        phone.ahead.stop()
        await phone.downloads.cancelAll()
        phone.store.claim(for: "u2")
        phone.ahead.ahead = .all
        phone.ahead.check()
        await phone.ahead.settled()
        #expect(phone.next.isEmpty && !FileManager.default.fileExists(atPath: phone.store.root.appending(path: "ahead.json").path(percentEncoded: false)))
    }

    // MARK: Finished books

    @Test func aFinishedBookLeavesOnceTheServerHasIt() async throws {
        let phone = DownloadingPhone(.one)
        await phone.load()
        try await phone.download("s1")
        try await phone.arrive("s1")
        await phone.play("s1")
        #expect(phone.there == ["s1"])
        try await phone.arrive("s2")
        phone.server.signal = false
        await phone.end()
        // Heard with no connection: the server doesn't have it, so the book stays.
        #expect(phone.here.playing == "s2" && phone.there == ["s1", "s2"])
        phone.server.signal = true
        await phone.here.phone.comesToTheFront()
        await phone.load()
        #expect(phone.server.row("s1")?.isFinished == true && phone.there == ["s2"])
    }

    @Test func theBookInThePlayerStays() async throws {
        let phone = DownloadingPhone(.off)
        await phone.load()
        try await phone.download("s1")
        try await phone.arrive("s1")
        await phone.play("s1", for: 20)
        // Paused seconds before its end, which finishes it here and on the server.
        phone.clock.advance(5)
        phone.here.player.seek(to: 595)
        while phone.server.row("s1")?.isFinished != true || !phone.store.listening.records().isEmpty { await Task.yield() }
        await phone.load()
        #expect(phone.server.row("s1")?.isFinished == true && phone.there == ["s1"])
        await phone.here.player.stop()
        await phone.load()
        #expect(phone.there.isEmpty)
    }

    /// The person may go on with it here, or not have meant this device.
    @Test func aBookFinishedOnAnotherDeviceStays() async throws {
        let phone = DownloadingPhone(.off)
        await phone.load()
        for id in ["s1", "p1"] {
            try await phone.download(id)
            try await phone.arrive(id)
        }
        await phone.play("s1", for: 20)
        await phone.here.player.stop()
        for id in ["s1", "p1"] { phone.server.set(600, in: id, finished: true) }
        await phone.load()
        await phone.relaunch()
        #expect(phone.there == ["s1", "p1"])
        // Heard again and to its end here, it goes.
        await phone.play("s1", for: 60)
        await phone.here.player.resume()
        await phone.here.hearTheEnd()
        await phone.here.phone.callsEnd()
        await phone.here.player.stop()
        await phone.load()
        #expect(phone.there == ["p1"])
    }

    /// Finished here with no connection, and Unfold closed before the server knew.
    @Test func aFinishHereIsRememberedWhenUnfoldCloses() async throws {
        let phone = DownloadingPhone(.off)
        await phone.load()
        try await phone.download("s6")
        try await phone.arrive("s6")
        await phone.play("s6", for: 20)
        phone.server.signal = false
        await phone.end()
        #expect(phone.there == ["s6"])
        phone.server.signal = true
        await phone.relaunch()
        await phone.load()
        #expect(phone.server.row("s6")?.isFinished == true && phone.there.isEmpty)
    }

    /// Finished on the server, and then heard again with no connection: that is on this device alone.
    @Test func aBookWithListeningNotYetSentStays() async throws {
        let phone = DownloadingPhone(.off)
        await phone.load()
        try await phone.download("s1")
        try await phone.arrive("s1")
        phone.server.set(600, in: "s1", finished: true)
        await phone.here.library.load()
        phone.server.signal = false
        await phone.play("s1", for: 60)
        await phone.here.player.stop()
        phone.ahead.check()
        await phone.ahead.settled()
        #expect(phone.there == ["s1"])
    }

    @Test func booksFinishedBeforeItWasTurnedOnStay() async throws {
        let phone = DownloadingPhone(.off)
        phone.ahead.removesFinished = false
        await phone.load()
        for id in ["s1", "s2", "p1"] {
            try await phone.download(id)
            try await phone.arrive(id)
        }
        for id in ["s1", "s2"] { phone.server.set(600, in: id, finished: true) }
        await phone.load()
        #expect(phone.there == ["s1", "s2", "p1"])
        phone.ahead.removesFinished = true
        await phone.ahead.settled()
        await phone.relaunch()
        #expect(phone.there == ["s1", "s2", "p1"])
        // From then on, one finished goes, and one of the old ones too when it is heard once more.
        await phone.play("p1", for: 60)
        await phone.end()
        await phone.here.player.stop()
        await phone.load()
        #expect(phone.there == ["s1", "s2"])
        await phone.play("s1", for: 60)
        await phone.load()
        await phone.end()
        await phone.here.player.stop()
        await phone.load()
        #expect(phone.there == ["s2"])
    }

    @Test func aFinishedBookDownloadedAgainStays() async throws {
        let phone = DownloadingPhone(.off)
        phone.server.set(600, in: "p1", finished: true)
        await phone.load()
        try await phone.download("p1")
        try await phone.arrive("p1")
        await phone.load()
        #expect(phone.there == ["p1"])
    }

    @Test func aFinishedPickComesAndStaysUntilHeard() async throws {
        let phone = DownloadingPhone(.one)
        phone.server.set(600, in: "p1", finished: true)
        await phone.load()
        await phone.play("s1")
        await phone.here.upNext.add(["p1"])
        await phone.ahead.settled()
        try await phone.arrive("p1")
        await phone.load()
        #expect(phone.there.contains("p1"))
    }
}

/// A whole series taken off at once, what is here and what is on its way.
@MainActor
struct RemoveSeriesTests {
    @Test func aSeriesGoesAndDoesNotComeBackByItself() async throws {
        let phone = DownloadingPhone()
        await phone.load()
        await phone.play("s1")
        try await phone.arrive("s1")
        #expect(phone.downloads.state(of: "s1") == .downloaded && phone.next == ["s2", "s3"])
        await phone.downloads.remove(["s1", "s2", "s3"])
        await phone.ahead.settled()
        for id in ["s1", "s2", "s3"] { #expect(phone.downloads.state(of: id) == .none) }
        phone.ahead.check()
        await phone.ahead.settled()
        #expect(phone.next.isEmpty && phone.there.isEmpty)
    }
}

struct DownloadGroupTests {
    private func book(_ id: String, _ series: [(String, String?)]?) -> DownloadedBook {
        var book = DownloadedBook(id: id, title: "Title \(id)", author: "", duration: 1, chapters: [], files: [], downloadedAt: Date())
        book.series = series?.map { SeriesPlace(id: $0.0, name: "Series \($0.0)", number: $0.1) }
        return book
    }

    @Test func booksStandInTheirSeriesAndTheRestLast() {
        let groups = DownloadGroup.groups(of: [
            book("z", []), book("b10", [("b", "10")]), book("b2", [("b", "2")]), book("old", nil), book("bx", [("b", nil)]),
            book("both", [("b", "1"), ("a", "1")]), book("a2", [("a", "2")]), book("a3", [("a", "3")]), book("a4", [("a", "4")]),
            book("a5", [("a", "5"), ("c", "1")]),
        ])
        #expect(groups.map { $0.series?.name } == ["Series a", "Series b", nil])
        // The book in both stands where more of its series is.
        #expect(groups.map { $0.books.map(\.id) } == [["both", "a2", "a3", "a4", "a5"], ["b2", "b10", "bx"], ["old", "z"]])
        #expect(DownloadGroup.groups(of: []).isEmpty)
    }

    /// Books an older Unfold downloaded say nothing of their series or narrator.
    @MainActor @Test func learnsTheSeriesAndNarratorOfOldDownloads() async throws {
        let store = tempStore()
        try putDownloaded(try await expandedBook(), in: store)
        let id = try #require(store.all().first?.id)
        let net = FakeTransport { _ in
            HTTPResponse(status: 200, body: Data(#"{"id":"x","media":{"metadata":{"title":"A","narratorName":"Zoë Reader","series":[{"id":"s","name":"Saga","sequence":"2"},{"id":"t","name":"Other"}]}}}"#.utf8))
        }
        let client = ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net), transport: net)
        let model = DownloadsModel(store: store, fetcher: FakeFileFetcher())
        await model.resume(with: client)
        await model.resume(with: client)
        #expect(model.downloaded.first?.series == [SeriesPlace(id: "s", name: "Saga", number: "2"), SeriesPlace(id: "t", name: "Other", number: nil)])
        #expect(net.requests.count == 1 && store.book(id)?.series?.count == 2 && store.book(id)?.narrator == "Zoë Reader")
        // With no connection the Library is made of these.
        let shelves = Shelves(books: model.downloaded.map(\.summary), names: LibraryNames(), authors: [])
        #expect(shelves.narrators.map(\.name) == ["Zoë Reader"] && shelves.series.map(\.name) == ["Other", "Saga"])
        #expect(shelves.series.last?.entries.first?.number == "2")
    }
}
