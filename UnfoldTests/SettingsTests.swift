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
        case "/api/users": return ok(#"{"users":[{"id":"u1","username":"demo","type":"root","isActive":true},{"id":"u2","username":"guest","type":"user","isActive":true}]}"#)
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
struct SettingsTests {
    private let server = YearServer()

    private struct Shown {
        let app: AppModel
        let navigation: Navigation
        let window: UIWindow
    }

    private func start(isAdmin: Bool = false, playback: PlaybackSettings = PlaybackSettings(defaults: UserDefaults(suiteName: "unfold-settings-\(UUID().uuidString)")!),
                       store: DownloadStore? = nil) async -> AppModel {
        var me = person()
        me.isAdmin = isAdmin
        let store = store ?? DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(me), transport: server, downloadStore: store, playback: playback) { SilentEngine() }
        await app.start()
        await app.library?.load()
        return app
    }

    /// Settings in a window of its own, as tall as all of it.
    private func show(_ app: AppModel, page: SettingsPage? = nil, isWide: Bool = false) async throws -> Shown {
        let client = try #require(app.client)
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-settings-\(UUID().uuidString)")!)
        navigation.settingsPage = page
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: isWide ? 900 : 440, height: 1500)
        window.rootViewController = UIHostingController(rootView: SettingsView(client: client, navigation: navigation, isWide: isWide)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        return Shown(app: app, navigation: navigation, window: window)
    }

    /// Profile in a window like it.
    private func show(_ app: AppModel, profile navigation: Navigation) throws -> UIWindow {
        let client = try #require(app.client), library = try #require(app.library), player = try #require(app.player)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 440, height: 1500)
        window.rootViewController = UIHostingController(rootView: ProfileTab(library: library, player: player, client: client, navigation: navigation) {}
            .environment(navigation).environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        return window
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

    /// Where a card begins and ends, at the height of a word in it.
    private func card(with words: String, in window: UIWindow) throws -> ClosedRange<Int> {
        let line = try #require(try Screen.lines(of: window).first { $0.text.contains(words) }?.place, "\(words)")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = try #require(UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }.cgImage)
        let width = picture.width
        var bytes = [UInt8](repeating: 0, count: width * picture.height * 4)
        let context = try #require(CGContext(data: &bytes, width: width, height: picture.height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(picture, in: window.bounds)
        // The words' places count from below.
        let row = Int(window.bounds.height - line.midY) * width, page = bytes[row * 4]
        let card = (0..<width).filter { abs(Int(bytes[(row + $0) * 4]) - Int(page)) > 6 }
        return try #require(card.first)...(try #require(card.last))
    }

    /// A page may still slide in when its words can be read.
    private func settledCard(with words: String, in window: UIWindow) async throws -> ClosedRange<Int> {
        var last: ClosedRange<Int>?, now = try card(with: words, in: window)
        for _ in 0..<20 where now != last {
            try await Task.sleep(for: .milliseconds(500))
            (last, now) = (now, try card(with: words, in: window))
        }
        return now
    }

    /// The same column on every page, also where a Duo keeps its side free.
    @Test func theCardsOfSettingsStandWhereThoseOfProfileDo() async throws {
        let app = await start(), settings = try await show(app)
        try await expect(settings.window, says: ["Playback", "Sleep Timer"])
        let card = try await settledCard(with: "Playback", in: settings.window)
        settings.window.isHidden = true
        let profile = try show(app, profile: Navigation(defaults: UserDefaults(suiteName: "unfold-settings-\(UUID().uuidString)")!))
        defer { profile.isHidden = true }
        try await expect(profile, says: ["Listening Stats"], not: ["Playback"])
        let other = try await settledCard(with: "Listening Stats", in: profile)
        #expect(abs(card.lowerBound - other.lowerBound) <= 1 && abs(card.upperBound - other.upperBound) <= 1, "\(card) \(other)")
    }

    @Test func theRowsOfSettings() async throws {
        let shown = try await show(await start())
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Settings", "Playback", "Sleep Timer", "Downloads", "Appearance", "Server", "your server", "About"],
                         not: ["demo", "Bookmarks", "Sign Out", "Users", "2.39.0", "independent"])
    }

    @Test(arguments: [true, false]) func usersAreForAdmins(isAdmin: Bool) async throws {
        let shown = try await show(await start(isAdmin: isAdmin), page: .server)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: isAdmin ? ["Sign Out", "Users", "2", "Only admins see Users"] : ["Sign Out"], not: isAdmin ? [] : ["Users"])
    }

    @Test func aRefusedSignInIsInSettingsAndTheServersPageNamesTheBooks() async throws {
        let app = await start()
        var record = ListeningRecord(session: LocalSession(libraryItemId: "gone", displayTitle: "A Lost Book", displayAuthor: "", duration: 60,
                                                           startTime: 0, now: Date()))
        record.unsent = 60
        record.refusals = 3
        record.refusedAt = Date().timeIntervalSince1970 * 1000
        try app.downloadStore.listening.save(record)
        await app.sync?.refresh()
        server.refuseSignIn()
        await app.library?.load()
        for _ in 0..<100 where !app.signInNeeded { try await Task.sleep(for: .milliseconds(50)) }
        app.isAskingToSignIn = false
        #expect(app.signInNeeded)
        for (page, says, headers) in [(nil, ["Sign In Again", "Not Synced"], []), (.server, ["Sign In Again", "A Lost Book", "safe on this device"], ["Not Taken by Your Server"])] as [(SettingsPage?, [String], [String])] {
            let shown = try await show(app, page: page)
            defer { shown.window.isHidden = true }
            try await expect(shown.window, says: says, headers: headers)
        }
    }

    // MARK: The pages

    @Test func everySettingOfPlaybackIsThereAndWorks() async throws {
        let defaults = UserDefaults(suiteName: "unfold-settings-\(UUID().uuidString)")!
        let settings = PlaybackSettings(defaults: defaults)
        settings.skipBack = 45
        settings.skipForward = 60
        settings.newBookSpeed = 1.5
        let shown = try await show(await start(playback: settings), page: .playback)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Skip Back", "45 Seconds", "Skip Forward", "60 Seconds", "Speed for New Books", "1.5", "Rewind When You Come Back",
                                              "5 to 30 seconds", "after a longer break", "Lock the Progress Bar", "Also on the Lock Screen"],
                         not: ["Continue the Series", "Words Under"])
        let toggles = switches(on: shown)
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
        try await expect(shown.window, says: ["Shake for 5 More Minutes", "last two minutes", "Rewind After Sleep", "2 Minutes", "Auto Sleep Timer", "at night", "Not with CarPlay"])
        try await flip(try #require(switches(on: shown).first))
        #expect(!settings.isShakeOn && !settings.isNightOn)
    }

    @Test func theSettingsOfDownloadsAreThereAndWork() async throws {
        let app = await start()
        let ahead = try #require(app.ahead)
        let before = (ahead.ahead, ahead.usesMobileData, ahead.removesFinished)
        defer { (ahead.ahead, ahead.usesMobileData, ahead.removesFinished) = before }
        (ahead.ahead, ahead.usesMobileData, ahead.removesFinished) = (.three, false, true)
        let shown = try await show(app, page: .downloads)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Download Ahead", "Next 3", "Downloads the book you", "5 GB", "Use Cellular Data", "Remove When Finished", "Downloaded Books", "None", "free on this"])
        let toggles = switches(on: shown)
        try #require(toggles.count == 2)
        for toggle in toggles { try await flip(toggle) }
        #expect(ahead.usesMobileData && !ahead.removesFinished)
    }

    @Test func signingOutAsksFirst() async throws {
        let app = await start()
        let shown = try await show(app, page: .server)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Sign Out"])
        // The last row.
        let list = try #require(subviews(UICollectionView.self, in: shown.window).last { $0.numberOfSections > 2 })
        list.delegate?.collectionView?(list, performPrimaryActionForItemAt: IndexPath(item: 0, section: list.numberOfSections - 1))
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

    @Test func everyRowHasItsPage() async throws {
        let app = await start(isAdmin: true)
        let expected: [(SettingsPage, [String])] = [
            (.server, ["Address", "books.example.com", "Audiobookshelf", "Version 2.39.0", "Signed In As", "demo", "All on your server", "Last Synced", "Users", "Sign Out"]),
            (.about, [AppName.name, AppName.version, "independent app"]),
            (.playback, ["Skip Back"]),
            (.sleep, ["Auto Sleep Timer"]),
            (.downloads, ["Download Ahead"]),
            (.appearance, ["Appearance", "Words Under"]),
        ]
        for (page, needed) in expected {
            let shown = try await show(app, page: page)
            defer { shown.window.isHidden = true }
            try await expect(shown.window, says: needed, "\(page)")
            #expect(subviews(UINavigationBar.self, in: shown.window).contains { $0.topItem?.title == page.title }, "\(page)")
        }
    }

    /// Settings has the options, the Library the books: the row between them.
    @Test func theDownloadedBooksAreInTheLibrary() {
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-settings-\(UUID().uuidString)")!)
        navigation.tab = .profile
        navigation.libraryPath = [.book("b1")]
        navigation.showDownloads()
        #expect(navigation.tab == .library && navigation.libraryPath.isEmpty && navigation.libraryPage == .downloads)
        navigation.lists[.downloads] = false
        navigation.tab = .profile
        navigation.showDownloads()
        #expect(navigation.tab == .library && navigation.libraryPath == [.downloads] && navigation.libraryPage == .books)
    }

    // MARK: What was here before

    /// All of Unfold, at one of its pages.
    private func showAll(_ app: AppModel, _ go: (Navigation) -> Void) async throws -> Shown {
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-settings-\(UUID().uuidString)")!)
        go(navigation)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let player = try #require(app.player), library = try #require(app.library), client = try #require(app.client)
        window.rootViewController = UIHostingController(rootView: MainView(library: library, player: player, client: client, tappedBook: .constant(nil),
                                                                          navigation: navigation)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        return Shown(app: app, navigation: navigation, window: window)
    }

    @Test func bookmarksAreAListOfTheLibraryAndPlayFromTheirPlace() async throws {
        let shown = try await showAll(await start()) {
            $0.lists[.bookmarks] = true
            $0.go(to: .bookmarks)
        }
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Bookmarks", "Book b1", "The bell rings", "1:02:03"])
        // The first book, and its bookmark.
        let list = try #require(subviews(UICollectionView.self, in: shown.window).first { $0.numberOfSections == 2 })
        #expect((0..<2).map { list.numberOfItems(inSection: $0) } == [2, 2])
        list.delegate?.collectionView?(list, performPrimaryActionForItemAt: IndexPath(item: 1, section: 0))
        #expect(try await becomes { shown.app.player?.elapsed == 3723 })
        #expect(shown.app.player?.session?.libraryItemId == "b1" && shown.app.player?.isPlaying == true)
        await shown.app.player?.stop()
        // Hidden like the other lists.
        shown.navigation.lists[.bookmarks] = false
        #expect(shown.navigation.libraryPage == .books)
        try await expect(shown.window, says: ["Series"], not: ["Bookmarks"])
    }

    @Test func withNoConnectionThePagesSayWhy() async throws {
        server.loseSignal()
        let app = await start()
        for go in [{ $0.tab = .profile }, { $0.go(to: .bookmarks) }] as [(Navigation) -> Void] {
            let shown = try await showAll(app, go)
            defer { shown.window.isHidden = true }
            try await expect(shown.window, says: ["Can't Load", "Try Again"])
        }
    }

    // MARK: Folding and turning

    @Test func heldWideTheRowsAndThePageAreSideBySide() async throws {
        let app = await start()
        var shown = try await show(app, isWide: true)
        try await expect(shown.window, says: ["Skip Back", "Server"])
        shown.window.isHidden = true
        shown = try await show(app, page: .downloads, isWide: true)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Server", "Download Ahead"])
        shown.navigation.settingsPage = .sleep
        try await expect(shown.window, says: ["Rewind After Sleep"])
    }

    @Test func theRowsGoAwayAndComeBackWhereTheyWere() async throws {
        let shown = try await show(await start(), page: .playback, isWide: true)
        defer { shown.window.isHidden = true }
        // Low enough that the rows scroll.
        shown.window.frame.size.height = 300
        func bars() -> [UINavigationBar] {
            subviews(UINavigationBar.self, in: shown.window).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        }
        try await expect(shown.window, says: ["Skip Back"])
        #expect(bars().map(\.buttonNames) == [["Hide List"], []])
        let rows = try #require(subviews(UICollectionView.self, in: shown.window).min { $0.convert(CGPoint.zero, to: nil).x < $1.convert(CGPoint.zero, to: nil).x })
        rows.setContentOffset(CGPoint(x: 0, y: 60), animated: false)
        try await Task.sleep(for: .milliseconds(300))
        let place = rows.contentOffset
        #expect(place.y > 30)
        shown.navigation.areSettingsRowsHidden = true
        try await expect(shown.window, says: ["Skip Back"], not: ["Appearance"])
        #expect(bars().map(\.buttonNames) == [[], ["Show List"]])
        let page = try #require(bars().last)
        #expect(page.convert(CGPoint.zero, to: nil).x == 0 && page.bounds.width == 900)
        shown.navigation.areSettingsRowsHidden = false
        try await expect(shown.window, says: ["Appearance", "Skip Back"])
        #expect(rows.window != nil && rows.contentOffset == place)
    }

    /// Put away on the open Duo, and then folded.
    @Test func inANarrowWindowTheRowsAreAlwaysThere() async throws {
        let shown = try await show(await start())
        defer { shown.window.isHidden = true }
        shown.navigation.areSettingsRowsHidden = true
        try await expect(shown.window, says: ["Downloads", "Appearance", "Server"])
        #expect(!subviews(UINavigationBar.self, in: shown.window).flatMap(\.buttonNames).contains("Show List"))
    }

    /// The third tab is the one way in: Profile has no button for it. A tap on the tab of an open page goes back to the rows.
    @Test func settingsAreATabOfTheirOwn() async throws {
        let shown = try await showAll(await start()) { $0.tab = .profile }
        defer { shown.window.isHidden = true }
        shown.window.closed()
        try await expect(shown.window, says: ["Add Photo", "demo"], not: ["Sleep Timer"])
        #expect(!subviews(UINavigationBar.self, in: shown.window).flatMap(\.buttonNames).contains("Settings"))
        func tabs(in controller: UIViewController?) -> UITabBarController? {
            guard let controller else { return nil }
            return controller as? UITabBarController ?? controller.children.lazy.compactMap { tabs(in: $0) }.first
        }
        let bar = try #require(tabs(in: shown.window.rootViewController))
        #expect(bar.tabs.map(\.title) == ["Library", "Profile", "Settings"])
        shown.navigation.tab = .settings
        shown.navigation.settingsPage = .server
        try await expect(shown.window, says: ["Address", "Sign Out"])
        shown.navigation.settingsPage = nil
        try await expect(shown.window, says: ["Playback", "Sleep Timer"], not: ["Sign Out"])
    }

    @Test func theOpenPageStaysWhenTheWidthChanges() async throws {
        let app = await start()
        let shown = try await showAll(app) {
            $0.tab = .settings
            $0.settingsPage = .playback
        }
        let window = shown.window, navigation = shown.navigation
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        for size in [UIUserInterfaceSizeClass.regular, .compact, .regular, .compact] {
            window.traitOverrides.horizontalSizeClass = size
            try await Task.sleep(for: .seconds(1))
            #expect(navigation.settingsPage == .playback)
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
