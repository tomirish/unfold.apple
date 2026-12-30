import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// Two books with bookmarks, and a year of listening that a test can take away.
private final class YearServer: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [URLRequest] = []
    private var hasStats = true
    private var isLost = false
    private var isRefusing = false
    var requests: [URLRequest] { lock.withLock { log } }
    func forgetStats() { lock.withLock { hasStats = false } }
    func loseSignal() { lock.withLock { isLost = true } }
    func refuseSignIn() { lock.withLock { isRefusing = true } }

    private static func book(_ id: String) -> String {
        #"{"id":"\#(id)","media":{"metadata":{"title":"Book \#(id)","authorName":"Ben Example"},"duration":36000}}"#
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (stats, lost, refuses) = lock.withLock {
            log.append(request)
            return (hasStats, isLost, isRefusing)
        }
        if lost { throw URLError(.notConnectedToInternet) }
        let path = request.url?.path() ?? ""
        func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
        if path == "/status" { return ok(#"{"app":"audiobookshelf","serverVersion":"2.39.0","authMethods":["local"]}"#) }
        if refuses { return HTTPResponse(status: 401, body: Data()) }
        let now = Date().timeIntervalSince1970 * 1000
        switch path {
        case "/api/libraries": return ok(#"{"libraries":[{"id":"lib","name":"Audiobooks","mediaType":"book"}]}"#)
        case "/api/libraries/lib/items": return ok(#"{"results":[\#(Self.book("b1")),\#(Self.book("b2"))],"total":2}"#)
        case "/api/me/items-in-progress": return ok(#"{"libraryItems":[]}"#)
        case "/api/me":
            return ok(#"{"mediaProgress":[{"libraryItemId":"b2","currentTime":36000,"duration":36000,"isFinished":true,"finishedAt":\#(now)}],"bookmarks":[{"libraryItemId":"b1","time":3723,"title":"The bell rings","createdAt":2},{"libraryItemId":"b2","time":60,"title":"First frost","createdAt":1}]}"#)
        case "/api/me/listening-stats" where stats:
            let today = CalendarDay(Date(), in: .current)
            let days = (0..<3).map { #""\#(today.adding(-$0).key)":14400"# }.joined(separator: ",")
            return ok(#"{"totalTime":43200,"today":14400,"days":{\#(days)},"items":{},"recentSessions":[{"id":"s1","libraryItemId":"b1","displayTitle":"Book b1","timeListening":2520,"date":"\#(today.key)"}]}"#)
        default: break
        }
        if path.hasSuffix("/play"), let id = path.split(separator: "/").dropLast().last {
            return ok(#"{"id":"s-\#(id)","libraryItemId":"\#(id)","displayTitle":"Book \#(id)","currentTime":0,"duration":36000,"audioTracks":[{"index":1,"duration":36000}]}"#)
        }
        return HTTPResponse(status: path.contains("/session/") ? 200 : 404, body: Data("{}".utf8))
    }
}

@MainActor
@Suite(.serialized)
struct ProfileTests {
    private let server = YearServer()

    private struct Shown {
        let app: AppModel
        let navigation: Navigation
        let window: UIWindow
    }

    private func start(isAdmin: Bool = false, playback: PlaybackSettings = PlaybackSettings(defaults: UserDefaults(suiteName: "unfold-profile-\(UUID().uuidString)")!),
                       store: DownloadStore? = nil) async -> AppModel {
        var me = person()
        me.isAdmin = isAdmin
        let store = store ?? DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(me), transport: server, downloadStore: store, playback: playback) { SilentEngine() }
        await app.start()
        await app.library?.load()
        return app
    }

    /// Profile in a window of its own, as tall as all of it.
    private func show(_ app: AppModel, page: ProfilePage? = nil, isWide: Bool = false) async throws -> Shown {
        let player = try #require(app.player), client = try #require(app.client)
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-profile-\(UUID().uuidString)")!)
        navigation.profilePage = page
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: isWide ? 900 : 440, height: 1500)
        window.rootViewController = UIHostingController(rootView: ProfileView(player: player, client: client, navigation: navigation, isWide: isWide)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        return Shown(app: app, navigation: navigation, window: window)
    }

    private func subviews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + subviews(type, in: $0) }
    }

    /// The switches of a page from the top down.
    private func switches(on shown: Shown) -> [UISwitch] {
        subviews(UISwitch.self, in: shown.window).sorted { $0.convert(CGPoint.zero, to: nil).y < $1.convert(CGPoint.zero, to: nil).y }
    }

    private func flip(_ toggle: UISwitch) async throws {
        toggle.setOn(!toggle.isOn, animated: false)
        toggle.sendActions(for: .valueChanged)
        try await Task.sleep(for: .milliseconds(200))
    }

    // MARK: The top and the rows

    @Test func theYearIsTheOneStatsShows() async throws {
        let shown = try await show(await start())
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["demo", "books.example.com", "Books", "3 days", "In a Row", "Downloads", "Bookmarks", "Recent Listening",
                                              "Playback", "Sleep Timer", "Appearance", "Account and About"])
        let summary = try #require(shown.app.stats?.summary)
        #expect(summary.yearInFigures.map(\.name) == ["Books This Year", "This Year", "In a Row"]
            || summary.year.year != summary.today.year)
        #expect(summary.yearInFigures.map(\.value) == ["\(summary.finished?.count ?? -1)", "\(Int(summary.year.seconds / 3600)) h", "3 days"])
        // Stats opens with what Profile has, and asks for nothing again.
        let asked = server.requests.filter { $0.url?.path() == "/api/me/listening-stats" }.count
        await shown.app.stats?.open()
        #expect(asked == 1 && server.requests.filter { $0.url?.path() == "/api/me/listening-stats" }.count == 1)
    }

    /// No zeros and no error: the rest of the page is there.
    @Test(arguments: [true, false]) func withoutStatsTheFiguresAreLeftOut(isOffline: Bool) async throws {
        if isOffline { server.loseSignal() } else { server.forgetStats() }
        let shown = try await show(await start())
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["demo", "Playback", "Account and About"], not: ["Year", "In a Row", "reach"])
        #expect(shown.app.stats?.summary == nil)
    }

    /// Stats keeps last year up until the new one has listening.
    @Test func inJanuaryTheFiguresSayWhichYear() throws {
        let stats = try JSONDecoder().decode(ListeningStats.self, from: Data(#"{"totalTime":7200,"today":0,"days":{"2026-12-30":7200}}"#.utf8))
        let summary = ListeningSummary(stats: stats, finished: nil, now: Date(timeIntervalSince1970: 1_798_900_000), timeZone: .gmt, firstWeekday: 1)
        #expect(summary.yearInFigures.map(\.name) == ["In 2026", "In a Row"])
        let none = try JSONDecoder().decode(ListeningStats.self, from: Data(#"{"totalTime":0,"today":0,"days":{}}"#.utf8))
        #expect(ListeningSummary(stats: none, finished: [], now: Date(), timeZone: .gmt, firstWeekday: 1).yearInFigures.isEmpty)
    }

    @Test(arguments: [true, false]) func usersAreForAdmins(isAdmin: Bool) async throws {
        let shown = try await show(await start(isAdmin: isAdmin))
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: isAdmin ? ["Account", "Users"] : ["Account"], not: isAdmin ? [] : ["Users"])
    }

    @Test func aRefusedSignInAndRefusedBooksAreOnThePageItself() async throws {
        let app = await start()
        var record = ListeningRecord(session: LocalSession(libraryItemId: "gone", displayTitle: "A Lost Book", displayAuthor: "", duration: 60,
                                                           startTime: 0, now: Date()))
        record.unsent = 60
        record.refusals = 3
        record.refusedAt = Date().timeIntervalSince1970 * 1000
        try app.downloadStore.listening.save(record)
        server.refuseSignIn()
        await app.library?.load()
        for _ in 0..<100 where !app.signInNeeded { try await Task.sleep(for: .milliseconds(50)) }
        app.isAskingToSignIn = false
        let shown = try await show(app)
        defer { shown.window.isHidden = true }
        #expect(app.signInNeeded)
        try await expect(shown.window, says: ["Sign In Again", "A Lost Book", "safe on this device"], headers: ["Not Taken by Your Server"])
    }

    // MARK: The pages

    @Test func everySettingOfPlaybackIsThereAndWorks() async throws {
        let defaults = UserDefaults(suiteName: "unfold-profile-\(UUID().uuidString)")!
        let settings = PlaybackSettings(defaults: defaults)
        settings.skipBack = 45
        settings.skipForward = 60
        settings.newBookSpeed = 1.5
        let shown = try await show(await start(playback: settings), page: .playback)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Skip Back", "45 Seconds", "Skip Forward", "60 Seconds", "Speed for New Books", "1.5", "Rewind When You Come Back",
                                              "5 to 30 seconds", "after a longer break", "Continue the Series", "Lock the Progress Bar", "skip buttons still work",
                                              "Words Under the Player's Buttons"])
        let toggles = switches(on: shown)
        // The second is of Up Next.
        try #require(toggles.count == 4)
        let own = [toggles[0], toggles[2], toggles[3]]
        #expect(own.map(\.isOn) == [true, false, true])
        for toggle in own { try await flip(toggle) }
        #expect(!settings.rewinds && settings.isBarLocked && !settings.hasButtonWords)
        let next = PlaybackSettings(defaults: defaults)
        #expect(!next.rewinds && next.isBarLocked && !next.hasButtonWords && next.skipBack == 45)
    }

    @Test func everySettingOfSleepIsThereAndWorks() async throws {
        let settings = SleepSettings(), before = (settings.isShakeOn, settings.rewind)
        defer { (settings.isShakeOn, settings.rewind) = before }
        settings.isShakeOn = true
        settings.rewind = 120
        let shown = try await show(await start(), page: .sleep)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Start by Itself", "Always", "Shake for 5 More Minutes", "last two minutes", "Go Back After Sleep", "2 Minutes",
                                              "goes back further", "only has Bluetooth"])
        try await flip(try #require(switches(on: shown).last))
        #expect(!settings.isShakeOn && !settings.isNightOn)
    }

    @Test func theSettingsOfUpNextAndOfDownloadsAreThereAndWork() async throws {
        let app = await start()
        let upNext = try #require(app.upNext), ahead = try #require(app.ahead)
        let before = (upNext.continuesSeries, ahead.ahead, ahead.usesMobileData, ahead.removesFinished)
        defer { (upNext.continuesSeries, ahead.ahead, ahead.usesMobileData, ahead.removesFinished) = before }
        (upNext.continuesSeries, ahead.ahead, ahead.usesMobileData, ahead.removesFinished) = (true, .three, false, true)
        // Each in one place: what plays next, and what is kept on this device.
        let ofUpNext = ["Continue the Series", "end of a chapter"]
        let ofDownloads = ["Download Ahead", "Next 3", "5 GB", "Use Mobile Data", "Remove When Finished", "finished on this device"]
        for (page, here, elsewhere, all, mine) in [(ProfilePage.playback, ofUpNext, ofDownloads, 4, 1...1), (.downloads, ofDownloads, ofUpNext, 2, 0...1)] {
            let shown = try await show(app, page: page)
            defer { shown.window.isHidden = true }
            try await expect(shown.window, says: here, not: elsewhere, "\(page)")
            let toggles = switches(on: shown)
            try #require(toggles.count == all)
            for toggle in toggles[mine] { try await flip(toggle) }
        }
        #expect(!upNext.continuesSeries && ahead.usesMobileData && !ahead.removesFinished)
    }

    /// The value began a little to the right of the words above it.
    @Test(arguments: [(ProfilePage.sleep, "Go Back After Sleep", "2 Minutes"), (.downloads, "Download Ahead", "Next 3")])
    func aValueBelowItsWordsBeginsWhereTheyDo(page: ProfilePage, title: String, value: String) async throws {
        let app = await start()
        let sleep = SleepSettings(), ahead = try #require(app.ahead), before = (sleep.rewind, ahead.ahead)
        defer { (sleep.rewind, ahead.ahead) = before }
        (sleep.rewind, ahead.ahead) = (120, .three)
        let shown = try await show(app, page: page)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: [title, value])
        let lines = try Screen.lines(of: shown.window)
        let words = try #require(lines.first { $0.text.hasPrefix(title) }), below = try #require(lines.first { $0.text.hasPrefix(value) })
        #expect(abs(words.place.minX - below.place.minX) < 5, "\(words.place), \(below.place)")
    }

    @Test func signingOutAsksFirst() async throws {
        let app = await start()
        let shown = try await show(app, page: .account)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Sign Out"])
        let list = try #require(subviews(UICollectionView.self, in: shown.window).last { $0.numberOfItems(inSection: 0) == 3 })
        list.delegate?.collectionView?(list, performPrimaryActionForItemAt: IndexPath(item: 2, section: 0))
        func question() -> UIAlertController? {
            var top = shown.window.rootViewController
            while let next = top?.presentedViewController { top = next }
            return top as? UIAlertController
        }
        #expect(try await becomes { question() != nil })
        #expect(app.client != nil && !app.isSigningOut)
        let words = question()?.message ?? ""
        #expect(words.contains("downloads stay on this device until someone else signs in") && words.contains("sent when you sign in again"), "\(words)")
    }

    @Test func theOtherPagesHaveWhatSettingsHad() async throws {
        let app = await start(isAdmin: true)
        let expected: [(ProfilePage, [String])] = [
            (.downloads, ["No Downloads", "Settings", "Books on This Device", "Space Used", "Space Left"]),
            (.recent, ["Book b1", "42 min"]),
            (.account, ["Name", "demo", "Server", "books.example.com", "Sign Out", "Unfold", "Audiobookshelf", "2.39.0", "independent app"]),
            (.users, ["Users"]),
        ]
        for (page, needed) in expected {
            let shown = try await show(app, page: page)
            defer { shown.window.isHidden = true }
            try await expect(shown.window, says: needed, "\(page)")
            #expect(subviews(UINavigationBar.self, in: shown.window).contains { $0.topItem?.title == page.title }, "\(page)")
        }
    }

    @Test func bookmarksAreThereByBookAndPlayFromTheirPlace() async throws {
        let shown = try await show(await start(), page: .bookmarks)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Book b1", "The bell rings", "1:02:03", "Book b2", "First frost"])
        // The first book, and its bookmark.
        let list = try #require(subviews(UICollectionView.self, in: shown.window).first { $0.numberOfSections == 2 })
        #expect((0..<2).map { list.numberOfItems(inSection: $0) } == [2, 2])
        list.delegate?.collectionView?(list, performPrimaryActionForItemAt: IndexPath(item: 1, section: 0))
        for _ in 0..<60 where shown.app.player?.elapsed != 3723 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(shown.app.player?.session?.libraryItemId == "b1" && shown.app.player?.elapsed == 3723 && shown.app.player?.isPlaying == true)
        await shown.app.player?.stop()
    }

    @Test func withNoConnectionThePagesSayWhy() async throws {
        server.loseSignal()
        let app = await start()
        for page in [ProfilePage.bookmarks, .recent] {
            let shown = try await show(app, page: page)
            defer { shown.window.isHidden = true }
            try await expect(shown.window, says: ["Can't Load", "Try Again"], "\(page)")
        }
    }

    // MARK: Folding and turning

    @Test func heldWideTheRowsAndThePageAreSideBySide() async throws {
        let app = await start()
        var shown = try await show(app, isWide: true)
        try await expect(shown.window, says: ["Space Used", "Space Left"])
        shown.window.isHidden = true
        shown = try await show(app, page: .playback, isWide: true)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Account and About", "Skip Back"])
        shown.navigation.profilePage = .account
        try await expect(shown.window, says: ["independent app"])
    }

    @Test func theRowsGoAwayAndComeBackWhereTheyWere() async throws {
        let shown = try await show(await start(), page: .playback, isWide: true)
        defer { shown.window.isHidden = true }
        // Low enough that the rows scroll.
        shown.window.frame.size.height = 500
        func bars() -> [UINavigationBar] {
            subviews(UINavigationBar.self, in: shown.window).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        }
        try await expect(shown.window, says: ["Skip Back"])
        #expect(bars().map(\.buttonNames) == [["Hide List"], []])
        let rows = try #require(subviews(UICollectionView.self, in: shown.window).min { $0.convert(CGPoint.zero, to: nil).x < $1.convert(CGPoint.zero, to: nil).x })
        rows.setContentOffset(CGPoint(x: 0, y: 200), animated: false)
        try await Task.sleep(for: .milliseconds(300))
        let place = rows.contentOffset
        #expect(place.y > 100)
        shown.navigation.areProfileRowsHidden = true
        try await expect(shown.window, says: ["Skip Back"], not: ["Recent Listening"])
        #expect(bars().map(\.buttonNames) == [[], ["Show List"]])
        let page = try #require(bars().last)
        #expect(page.convert(CGPoint.zero, to: nil).x == 0 && page.bounds.width == 900)
        shown.navigation.areProfileRowsHidden = false
        try await expect(shown.window, says: ["Recent Listening", "Skip Back"])
        #expect(rows.window != nil && rows.contentOffset == place)
    }

    /// Put away on the open Duo, and then folded.
    @Test func inANarrowWindowTheRowsAreAlwaysThere() async throws {
        let shown = try await show(await start())
        defer { shown.window.isHidden = true }
        shown.navigation.areProfileRowsHidden = true
        try await expect(shown.window, says: ["Downloads", "Appearance", "Account and About"])
        #expect(subviews(UINavigationBar.self, in: shown.window).flatMap(\.buttonNames).isEmpty)
    }

    @Test func theOpenPageStaysWhenTheWidthChanges() async throws {
        let app = await start()
        let player = try #require(app.player), library = try #require(app.library), client = try #require(app.client)
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-profile-\(UUID().uuidString)")!)
        navigation.tab = .profile
        navigation.profilePage = .playback
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: MainView(library: library, player: player, client: client, tappedBook: .constant(nil),
                                                                          navigation: navigation)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        for size in [UIUserInterfaceSizeClass.regular, .compact, .regular, .compact] {
            window.traitOverrides.horizontalSizeClass = size
            try await Task.sleep(for: .seconds(1))
            #expect(navigation.profilePage == .playback)
            #expect(subviews(UINavigationBar.self, in: window).contains { $0.topItem?.title == "Playback" }, "\(size.rawValue)")
        }
    }

    // MARK: The photo

    private func made(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).pngData {
            color.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
        }
    }

    /// Kept for the next start and for signing in again, never sent, and gone with Sign Out.
    @Test func thePhotoStaysOnThisDeviceUntilSigningOut() async throws {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = await start(store: store)
        let photo = try #require(app.photo)
        await photo.choose { made(.green) }
        #expect(photo.picture != nil)
        await app.finishSignIn(person(access: "access-9"))
        #expect(app.photo === photo && photo.picture != nil)

        let next = await start(store: store)
        for _ in 0..<60 where next.photo?.picture == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(next.photo?.picture != nil)
        await next.signOut()
        #expect(next.photo == nil)
        #expect(!FileManager.default.fileExists(atPath: store.photoURL(of: person().account).path(percentEncoded: false)))
        // Not a byte of it left the device.
        #expect(server.requests.allSatisfy { ($0.httpBody?.count ?? 0) < 2000 })
    }

    @Test func someoneElseNeverSeesThePhoto() async throws {
        let app = await start()
        await app.photo?.choose { made(.green) }
        await app.finishSignIn(person("u2"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.credentials?.userID == "u2" && app.photo != nil && app.photo?.picture == nil)
    }
}
