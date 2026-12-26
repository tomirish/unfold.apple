import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// Home with the rows the listener chose, in a window of the test's own.
@MainActor
@Suite(.serialized)
struct HomePageTests {
    /// Two series of three, the first book of one of them finished, a single book under way, and a collection.
    private final class SeriesServer: HTTPTransport, @unchecked Sendable {
        private let small = SmallServer()
        private let lock = NSLock()
        private var log: [String] = []
        var asked: [String] { lock.withLock { log } }

        private static func item(_ id: String, _ title: String, _ series: String = "") -> String {
            #"{"id":"\#(id)","media":{"metadata":{"title":"\#(title)","authorName":"Ada Example","seriesName":"\#(series)"},"duration":36000}}"#
        }
        private let items = [item("b1", "Three Parts")] + (1...3).flatMap {
            [item("n\($0)", "Northern Line \($0)", "North #\($0)"), item("s\($0)", "Salt Harbor \($0)", "South #\($0)")]
        }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let path = request.url?.path() ?? ""
            lock.withLock { log.append(path) }
            func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
            if path.hasSuffix("/items") { return ok(#"{"results":[\#(items.joined(separator: ","))],"total":\#(items.count)}"#) }
            if path == "/api/me" {
                return ok(#"{"mediaProgress":[{"libraryItemId":"b1","currentTime":5000,"duration":36000,"isFinished":false,"lastUpdate":9},{"libraryItemId":"n1","currentTime":36000,"duration":36000,"isFinished":true,"lastUpdate":5}],"bookmarks":[]}"#)
            }
            if path.hasSuffix("/playlists") { return ok(#"{"results":[]}"#) }
            if path.hasSuffix("/collections") {
                return ok(#"{"results":[{"id":"c1","name":"Winter Evenings","books":[\#(items[3]),\#(items[6])]}]}"#)
            }
            return try await small.send(request)
        }
    }

    private struct Shown {
        let app: AppModel
        let home: HomeModel
        let engine: SilentEngine
        let navigation: Navigation
        let window: UIWindow

        /// The rows are kept on the device, for the next test too.
        @MainActor func close() {
            home.reset()
            window.isHidden = true
        }
    }

    private func show(_ server: SeriesServer = SeriesServer()) async throws -> Shown {
        final class Made { var engine: SilentEngine? }
        let made = Made()
        UserDefaults.standard.removeObject(forKey: HomeModel.layoutKey)
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)")
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: DownloadStore(root: folder)) {
            let engine = SilentEngine()
            made.engine = engine
            return engine
        }
        await app.start()
        let player = try #require(app.player), library = try #require(app.library), client = try #require(app.client), home = try #require(app.home)
        await library.load()
        await home.settled()
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-home-\(UUID().uuidString)")!)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: MainView(library: library, player: player, client: client, tappedBook: .constant(nil),
                                                                          navigation: navigation)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1))
        return Shown(app: app, home: home, engine: try #require(made.engine), navigation: navigation, window: window)
    }

    /// First in the list, so that it is on the smallest screen too.
    private func putFirst(_ row: HomeRow, _ home: HomeModel) {
        home.layout[row] = true
        if let place = home.layout.rows.firstIndex(of: row) { home.layout.move(from: [place], to: 0) }
    }

    @Test func aFinishedBookPutsTheNextOneOnHome() async throws {
        let shown = try await show()
        defer { shown.close() }
        #expect(shown.home.continueSeries.map(\.id) == ["n2"] && shown.home.discover.map(\.id) == ["s1"])
        putFirst(.discover, shown.home)
        putFirst(.continueSeries, shown.home)
        try await expect(shown.window, says: ["Continue Series", "Northern Line 2", "Book 2 of 3"])
        shown.home.layout[.continueSeries] = false
        try await expect(shown.window, says: ["Discover", "Salt Harbor 1"], not: ["Continue Series"])
    }

    @Test func aTitleOpensAllOfItsBooks() async throws {
        let shown = try await show()
        defer { shown.close() }
        shown.navigation.homePath = [.row(.recentlyAdded)]
        try await expect(shown.window, says: ["Recently Added", "Northern Line 1", "Finished"])
        shown.navigation.homePath = [.row(.listenAgain)]
        try await expect(shown.window, says: ["Listen Again", "Northern Line 1"], not: ["Northern Line 2"])
    }

    /// The Library's lists were never loaded here: the page has what Home keeps.
    @Test func aCollectionIsARowAndAPageWithNoRequestOnOpening() async throws {
        let server = SeriesServer()
        let shown = try await show(server)
        defer { shown.close() }
        #expect(!server.asked.contains { $0.contains("collections") || $0.contains("listening-stats") })
        let books = try #require(shown.app.library?.books.filter { ["n2", "s3"].contains($0.id) })
        shown.home.choose(BookList(kind: .collection, id: "c1", name: "Winter Evenings", books: books))
        putFirst(.list("c1"), shown.home)
        await shown.app.library?.load()
        await shown.home.settled()
        try await expect(shown.window, says: ["Winter Evenings", "Salt Harbor 3"])
        #expect(!server.asked.contains { $0.contains("collections") })
        shown.navigation.homePath = [.list("c1")]
        try await expect(shown.window, says: ["Winter Evenings", "2 books"])
    }

    @Test func customizeHomeNamesAndExplainsEveryRow() async throws {
        let shown = try await show()
        defer { shown.close() }
        shown.window.rootViewController = UIHostingController(rootView: CustomizeHome(home: shown.home, library: try #require(shown.app.library),
                                                                                      browse: try #require(shown.app.browse), client: try #require(shown.app.client)) {
            $0 == .continueSeries || $0 == .listenAgain
        })
        try await expect(shown.window, says: ["Customize Home", "Continue Listening", "Always shown", "Up Next", "Continue Series", "Nothing to show right now"])
        // Not of a row that is off.
        shown.home.layout[.continueSeries] = false
        try await expect(shown.window, says: ["Continue Series"], not: ["Nothing to show right now"])
        // The switches of a list with handles can still be used.
        func switches(in view: UIView) -> [UISwitch] { view.subviews.flatMap { (($0 as? UISwitch).map { [$0] } ?? []) + switches(in: $0) } }
        let first = try #require(switches(in: shown.window).min { $0.convert(CGPoint.zero, to: nil).y < $1.convert(CGPoint.zero, to: nil).y })
        #expect(first.isOn && first.isEnabled)
        first.setOn(false, animated: false)
        first.sendActions(for: .valueChanged)
        #expect(try await becomes { !shown.home.layout[.upNext] })
    }

    /// As in `TabsTests`, with rows that are worked out from the places.
    @Test func aBookThatPlaysWorksNothingOutAgain() async throws {
        let shown = try await show()
        defer { shown.close() }
        let player = try #require(shown.app.player), library = try #require(shown.app.library)
        await player.play("b1")
        try await Task.sleep(for: .seconds(1))
        let before = Redraws.counts, turns = library.turns
        for second in 1...45 {
            shown.engine.reach(5000 + Double(second))
            await player.tick()
            if second % 15 == 0 {
                library.note(MediaProgress(libraryItemId: "b1", currentTime: 5000 + Double(second), duration: 36_000, isFinished: false))
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(Array(Redraws.counts.filter { $0.value != before[$0.key] }.keys) == ["CurrentBookBar"])
        #expect(library.turns == turns)
        await player.stop()
    }
}
