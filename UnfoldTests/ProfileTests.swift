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
        try await Task.sleep(for: .seconds(1.5))
        return Shown(app: app, navigation: navigation, window: window)
    }

    /// The words on it, with those of a broken line together.
    private func words(on shown: Shown) throws -> String { try wordsSeen(on: shown.window).replacing("\n", with: " ") }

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
        let summary = try #require(shown.app.stats?.summary)
        #expect(summary.yearInFigures.map(\.name) == ["Books This Year", "This Year", "In a Row"]
            || summary.year.year != summary.today.year)
        #expect(summary.yearInFigures.map(\.value) == ["\(summary.finished?.count ?? -1)", "\(Int(summary.year.seconds / 3600)) h", "3 days"])
        let seen = try words(on: shown)
        for word in ["demo", "books.example.com", "Books", "3 days", "In a Row", "Downloads", "Bookmarks", "Recent Listening", "Playback",
                     "Sleep Timer", "Up Next", "Account", "Help and About"] {
            #expect(seen.contains(word), "\(word) in \(seen)")
        }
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
        let seen = try words(on: shown)
        #expect(shown.app.stats?.summary == nil)
        #expect(!seen.contains("Year") && !seen.contains("In a Row") && !seen.contains("reach"), "\(seen)")
        #expect(seen.contains("demo") && seen.contains("Playback") && seen.contains("Help and About"), "\(seen)")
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
        #expect(try words(on: shown).contains("Users") == isAdmin)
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
        let seen = try words(on: shown)
        #expect(app.signInNeeded && seen.contains("Sign In Again"), "\(seen)")
        #expect(seen.localizedCaseInsensitiveContains("Not Taken by Your Server") && seen.contains("A Lost Book") && seen.contains("safe on this device"), "\(seen)")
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
        let seen = try words(on: shown)
        for word in ["Skip Back", "45 Seconds", "Skip Forward", "60 Seconds", "Speed for New Books", "1.5", "Rewind When You Come Back", "5 to 30 seconds",
                     "Lock the Progress Bar", "skip buttons still work"] {
            #expect(seen.contains(word), "\(word) in \(seen)")
        }
        let toggles = switches(on: shown)
        try #require(toggles.count == 2)
        #expect(toggles.map(\.isOn) == [true, false])
        for toggle in toggles { try await flip(toggle) }
        #expect(!settings.rewinds && settings.isBarLocked)
        let next = PlaybackSettings(defaults: defaults)
        #expect(!next.rewinds && next.isBarLocked && next.skipBack == 45)
    }

    @Test func everySettingOfSleepIsThereAndWorks() async throws {
        let settings = SleepSettings(), before = (settings.isShakeOn, settings.rewind)
        defer { (settings.isShakeOn, settings.rewind) = before }
        settings.isShakeOn = true
        settings.rewind = 120
        let shown = try await show(await start(), page: .sleep)
        defer { shown.window.isHidden = true }
        let seen = try words(on: shown)
        for word in ["Start by Itself", "Always", "Shake for 5 More Minutes", "last two minutes", "Go Back After Sleep", "2 Minutes", "the longer of the two"] {
            #expect(seen.contains(word), "\(word) in \(seen)")
        }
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
        for (page, here, elsewhere, count) in [(ProfilePage.upNext, ofUpNext, ofDownloads, 1), (.downloads, ofDownloads, ofUpNext, 2)] {
            let shown = try await show(app, page: page)
            defer { shown.window.isHidden = true }
            let seen = try words(on: shown)
            for word in here { #expect(seen.contains(word), "\(page): \(word) in \(seen)") }
            for word in elsewhere { #expect(!seen.contains(word), "\(page): \(word) in \(seen)") }
            let toggles = switches(on: shown)
            try #require(toggles.count == count)
            for toggle in toggles { try await flip(toggle) }
        }
        #expect(!upNext.continuesSeries && ahead.usesMobileData && !ahead.removesFinished)
    }

    @Test func theOtherPagesHaveWhatSettingsHad() async throws {
        let app = await start(isAdmin: true)
        let expected: [(ProfilePage, [String])] = [
            (.downloads, ["No Downloads", "Settings", "Books on This Device", "Room Left"]),
            (.recent, ["Book b1", "42 min"]),
            (.account, ["Name", "demo", "Server", "books.example.com", "Sign Out"]),
            (.users, ["Users"]),
            (.help, ["Unfold", "Audiobookshelf", "2.39.0", "independent app"]),
        ]
        for (page, needed) in expected {
            let shown = try await show(app, page: page)
            defer { shown.window.isHidden = true }
            let seen = try words(on: shown)
            for word in needed { #expect(seen.contains(word), "\(page): \(word) in \(seen)") }
            #expect(subviews(UINavigationBar.self, in: shown.window).contains { $0.topItem?.title == page.title }, "\(page)")
        }
    }

    @Test func bookmarksAreThereByBookAndPlayFromTheirPlace() async throws {
        let shown = try await show(await start(), page: .bookmarks)
        defer { shown.window.isHidden = true }
        let seen = try words(on: shown)
        for word in ["Book b1", "The bell rings", "1:02:03", "Book b2", "First frost"] { #expect(seen.contains(word), "\(word) in \(seen)") }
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
            let seen = try words(on: shown)
            #expect(seen.contains("Can't Load") && seen.contains("Try Again"), "\(page): \(seen)")
        }
    }

    // MARK: Folding and turning

    @Test func heldWideTheRowsAndThePageAreSideBySide() async throws {
        let app = await start()
        var shown = try await show(app, isWide: true)
        #expect(try words(on: shown).contains("Room Left"))
        shown.window.isHidden = true
        shown = try await show(app, page: .playback, isWide: true)
        defer { shown.window.isHidden = true }
        let seen = try words(on: shown)
        #expect(seen.contains("Help and About") && seen.contains("Skip Back"), "\(seen)")
        shown.navigation.profilePage = .help
        try await Task.sleep(for: .seconds(1))
        #expect(try words(on: shown).contains("independent app"))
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
