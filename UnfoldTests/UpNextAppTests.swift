import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// Four books of a series and one outside it, with the playlist Up Next is kept in.
final class SeriesServer: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var picks: [String] = []
    private var isLost = false
    var picked: [String] { lock.withLock { picks } }
    func loseSignal(_ lost: Bool = true) { lock.withLock { isLost = lost } }

    private static let ids = ["n1", "n2", "n3", "n4", "alone"]
    private func book(_ id: String) -> String {
        let number = id.dropFirst(), series = id == "alone" ? "" : #","seriesName":"North #\#(number)","series":[{"id":"north","name":"North","sequence":"\#(number)"}]"#
        return #"{"id":"\#(id)","libraryId":"lib","media":{"metadata":{"title":"Book \#(id)","authorName":"Ben Example"\#(series)},"duration":36000,"size":300000000,"tracks":[{"index":1,"duration":36000,"mimeType":"audio/mpeg","contentUrl":"/api/items/\#(id)/file/1"}]}}"#
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let path = request.url?.path() ?? "", parts = path.split(separator: "/").map(String.init)
        func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
        return try lock.withLock {
            if isLost { throw URLError(.notConnectedToInternet) }
            func list() -> String {
                let items = picks.map { #"{"libraryItemId":"\#($0)","libraryItem":\#(book($0))}"# }.joined(separator: ",")
                return #"{"id":"p1","name":"Up Next","description":"The books up next in Unfold.","createdAt":1,"items":[\#(items)]}"#
            }
            if path == "/status" { return ok(#"{"app":"audiobookshelf","serverVersion":"2.39.0","authMethods":["local"]}"#) }
            if path == "/api/libraries" { return ok(#"{"libraries":[{"id":"lib","name":"Audiobooks","mediaType":"book"}]}"#) }
            if path == "/api/me" { return ok(#"{"mediaProgress":[{"libraryItemId":"n1","currentTime":5000,"duration":36000,"isFinished":false}],"permissions":{"download":false}}"#) }
            if path.hasSuffix("/items-in-progress") { return ok(#"{"libraryItems":[\#(book("n1"))]}"#) }
            if path.hasSuffix("/items") {
                let ids = request.url?.query()?.contains("filter") == true ? Self.ids.dropLast() : Self.ids[...]
                return ok(#"{"results":[\#(ids.map(book).joined(separator: ","))],"total":\#(ids.count)}"#)
            }
            if path.contains("playlists") {
                let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let sent = (body?["items"] as? [[String: String]] ?? []).compactMap { $0["libraryItemId"] }
                if parts.last == "remove" { picks.removeAll(where: sent.contains) } else if parts.last == "add" { picks += sent } else if !sent.isEmpty { picks = sent }
                return ok(parts[1] == "libraries" ? #"{"results":[\#(picks.isEmpty ? "" : list())]}"# : list())
            }
            if parts.count == 4, parts[3] == "play" {
                return ok(#"{"id":"s-\#(parts[2])","libraryItemId":"\#(parts[2])","displayTitle":"Book \#(parts[2])","currentTime":5000,"duration":36000,"audioTracks":[{"index":1,"duration":36000}]}"#)
            }
            if parts.count == 3, parts[1] == "items" { return ok(book(parts[2])) }
            return HTTPResponse(status: path.contains("/session/") || request.httpMethod == "PATCH" ? 200 : 404, body: Data("{}".utf8))
        }
    }
}

/// The screens of Up Next and Downloads in the whole app, in each of their states.
@MainActor
@Suite(.serialized)
struct UpNextAppTests {
    private let server = SeriesServer()

    private func open() async throws -> (AppModel, UpNextModel, AheadDownloads) {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: store) { SilentEngine() }
        await app.start()
        await app.library?.load()
        let upNext = try #require(app.upNext), ahead = try #require(app.ahead)
        await upNext.refresh()
        return (app, upNext, ahead)
    }

    /// Lays a page out in a window and reads it there.
    private func expect(_ page: some View, of app: AppModel, says wanted: [String], not unwanted: [String] = [],
                        at place: SourceLocation = #_sourceLocation) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: page.environment(app))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await UnfoldTests.expect(window, says: wanted, not: unwanted, at: place)
    }

    private func panel(_ app: AppModel) throws -> some View {
        PanelView(panel: .upNext, player: try #require(app.player), client: try #require(app.client), bookmarks: nil) {}
    }

    @Test func theSeriesFollowsAndAPickGoesFirst() async throws {
        let (app, upNext, _) = try await open()
        #expect(upNext.books.map(\.id) == ["n2", "n3", "n4"] && upNext.picked.isEmpty)
        try await expect(try panel(app), of: app, says: ["Book n2"], not: ["Your Picks"])
        await upNext.add(["alone"])
        #expect(server.picked == ["alone"] && upNext.books.first?.id == "alone")
        try await expect(try panel(app), of: app, says: ["Book alone", "Your Picks", "Book n2"])
        await upNext.remove(["alone"])
        #expect(server.picked.isEmpty && upNext.books.count == 3)
    }

    @Test func withTheSeriesOffThereIsNothing() async throws {
        let (app, upNext, _) = try await open()
        defer { upNext.continuesSeries = true }
        upNext.continuesSeries = false
        #expect(upNext.books.isEmpty)
        try await expect(try panel(app), of: app, says: ["Nothing Up Next"])
    }

    @Test func withNoConnectionItSaysWhy() async throws {
        let (app, upNext, _) = try await open()
        server.loseSignal()
        await upNext.add(["alone"])
        #expect(upNext.problem == ABSError.offline.message && upNext.books.map(\.id) == ["n2", "n3", "n4"])
        try await expect(try panel(app), of: app, says: ["reach the server"])
    }

    /// What is left of a book that was begun, the length of one that wasn't, and what can't play now.
    @Test func aBookSaysWhatIsLeftOfItOrThatItNeedsAConnection() async throws {
        let (app, upNext, _) = try await open()
        let library = try #require(app.library), player = try #require(app.player), client = try #require(app.client)
        library.note(MediaProgress(libraryItemId: "alone", currentTime: 18_000, duration: 36_000, isFinished: false))
        await upNext.add(["alone"])
        try await expect(try panel(app), of: app, says: ["Ben Example · 5 h left", "Ben Example · 10 h"], not: ["Needs a connection"])
        // Its page takes it off again.
        try await expect(BookView(bookID: "alone", player: player, client: client) {}, of: app, says: ["Resume", "Take Off Up Next"], not: ["In Up Next", "Starts at"])
        server.loseSignal()
        await library.load()
        #expect(library.isOffline)
        try await expect(try panel(app), of: app, says: ["Book alone", "Needs a connection"], not: ["5 h left"])
    }

    /// The bar said "No connection" under the title of the book that had played.
    @Test func whatDidNotPlayIsNamed() async throws {
        let (app, _, _) = try await open()
        let player = try #require(app.player), client = try #require(app.client), library = try #require(app.library)
        await player.play("n1")
        server.loseSignal()
        await app.play("n2")
        #expect(player.session?.libraryItemId == "n1" && player.isPlaying)
        #expect(app.playProblem == "Couldn't play “Book n2”. No connection. Downloaded books play without one.")
        try await expect(PlayerControls(player: player, client: client, bookmarks: nil, panel: .constant(nil), compact: true), of: app,
                         says: ["Book n1", "Couldn't play", "Book n2"])
        try await expect(PlayerNotice(), of: app, says: ["Couldn't play", "Book n2", "No connection"])
        try await expect(CurrentBookBar(library: library, player: player, client: client) { _ in }, of: app, says: ["Book n1", "left"], not: ["connection"])
        // The page of the book that failed says why, and no other one.
        server.loseSignal(false)
        try await expect(BookView(bookID: "n2", player: player, client: client) {}, of: app, says: ["Book n2", "No connection"])
        try await expect(BookView(bookID: "n3", player: player, client: client) {}, of: app, says: ["Book n3"], not: ["connection"])
        app.forgetPlayProblem()
        #expect(app.playProblem == nil && player.failure(of: "n2") != nil)
        await player.stop()
    }

    @Test func withNoConnectionTheDetailsSayWhy() async throws {
        let (app, _, _) = try await open()
        let player = try #require(app.player), client = try #require(app.client)
        await player.play("n1")
        server.loseSignal()
        try await expect(PanelView(panel: .details, player: player, client: client, bookmarks: nil) {}, of: app, says: ["Can't Load", "reach the server", "Try Again"])
        server.loseSignal(false)
        try await expect(PanelView(panel: .details, player: player, client: client, bookmarks: nil) {}, of: app, says: ["Ben Example", "10 h"], not: ["Try Again"])
        await player.stop()
    }

    @Test func theFirstSettingsAreThoseAgreed() async throws {
        for key in [AheadDownloads.aheadKey, AheadDownloads.mobileKey, AheadDownloads.removeKey, UpNextModel.continuesKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        let (_, upNext, ahead) = try await open()
        #expect(ahead.ahead == .two && !ahead.usesMobileData && ahead.removesFinished && upNext.continuesSeries)
    }

    @Test func downloadsSayWhyBooksWait() async throws {
        let (app, _, ahead) = try await open()
        ahead.check()
        await ahead.settled()
        #expect(ahead.isNotAllowed && ahead.waiting.map(\.id) == ["n1", "n2", "n3"])
        let tools = try tools(app)
        try await expect(NavigationStack { DownloadsView(tools: tools) }, of: app, says: ["this account", "No Downloads"])
    }

    private func tools(_ app: AppModel) throws -> LibraryTools {
        LibraryTools(library: try #require(app.library), browse: try #require(app.browse), player: try #require(app.player), client: try #require(app.client)) { _ in }
    }

    private func keep(_ id: String, in app: AppModel) throws {
        let file = DownloadedBook.File(track: AudioTrack(index: 1, duration: 36_000), name: "track-1.mp3")
        try app.downloadStore.save(DownloadedBook(id: id, title: "Book \(id)", author: "Ben Example", duration: 36_000, chapters: [], files: [file], downloadedAt: Date()))
        try Data(count: 2_000_000).write(to: app.downloadStore.fileURL(for: id, name: file.name))
        app.downloads.reload()
    }

    /// The word in the player's menu was only a state, and could not be pressed.
    @Test func aMenuOffersWhatCanBeDoneWithTheDownload() async throws {
        let (app, _, _) = try await open()
        let button = DownloadMenuButton(bookID: "n3", asksToRemove: .constant(false), problem: .constant(nil))
        try await expect(button, of: app, says: ["Download"], not: ["Remove"])
        try keep("n3", in: app)
        try await expect(button, of: app, says: ["Remove Download"])
    }

    @Test func theQuestionSaysWhatTheBookInThePlayerNeeds() {
        #expect(RemoveQuestion.words(isPDF: false, isInPlayer: true).contains("needs a connection to go on"))
        #expect(RemoveQuestion.words(isPDF: false, isInPlayer: false).contains("stream or download again") && RemoveQuestion.words(isPDF: true, isInPlayer: false).contains("read or"))
    }

    /// The button went away for a thin line while the book came.
    @Test func aDownloadUnderWayKeepsTheButtonsShape() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        final class Halves { var sizes: [CGSize] = [.zero, .zero] }
        /// The two halves in a book page's place for them.
        func halves(_ button: some View) async throws -> [CGSize] {
            let halves = Halves()
            let buttons = BookButtons {
                button.onGeometryChange(for: CGSize.self) { $0.size } action: { halves.sizes[0] = $0 }
                Button {} label: { HalfLabel(title: "Take Off Up Next", symbol: "minus.circle") }
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { halves.sizes[1] = $0 }
            }
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: buttons.buttonStyle(.bordered).frame(width: 350))
            window.isHidden = false
            defer { window.isHidden = true }
            #expect(try await becomes { halves.sizes.allSatisfy { $0.width > 0 } })
            return halves.sizes
        }
        let coming = try await halves(DownloadingButton(part: 0.4) {})
        let before = try await halves(Button {} label: { HalfLabel(title: "Download", symbol: "arrow.down.circle") })
        for (now, then) in zip(coming, before) { #expect(abs(now.width - then.width) < 1 && abs(now.height - then.height) < 1, "\(coming), \(before)") }
        #expect(abs(coming[0].width - coming[1].width) < 1 && coming[0].width < 200, "\(coming)")
    }

    @Test func aTapOnTheDownloadUnderWayStopsIt() async throws {
        final class Taps { var count = 0 }
        let taps = Taps(), scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: List { DownloadingButton(part: 0.4) { taps.count += 1 } })
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func lists(_ view: UIView) -> [UICollectionView] { (view as? UICollectionView).map { [$0] } ?? view.subviews.flatMap(lists) }
        #expect(try await becomes { lists(window).first?.numberOfSections == 1 })
        let list = try #require(lists(window).first)
        list.delegate?.collectionView?(list, performPrimaryActionForItemAt: IndexPath(item: 0, section: 0))
        #expect(try await becomes { taps.count == 1 })
    }

    /// A dot alone at the start of a line stood there for nothing.
    @Test func aDotNeverBeginsOrEndsALine() {
        #expect("Ada Example · Read by Cy Reader".dotted(.large) == "Ada Example\u{a0}·\u{a0}Read by Cy Reader")
        #expect("Ada Example · Read by Cy Reader".dotted(.accessibility1) == "Ada Example\nRead by Cy Reader")
    }

    /// The library's row, with what each list has of its own.
    @Test func theListsHaveTheRowOfTheLibrary() async throws {
        let (app, upNext, _) = try await open()
        try keep("n3", in: app)
        let tools = try tools(app)
        await app.browse?.settled()
        try await expect(NavigationStack { DownloadsView(tools: tools) }, of: app, says: ["Book n3", "Ben Example", "10 h · 2 MB"])
        await upNext.add(["alone"])
        try await expect(UpNextPage(tools: tools), of: app, says: ["Your Picks", "Book alone", "Ben Example", "10 h", "The Rest of North", "Book n2", "Continue the Series"], not: ["Settings"])
    }
}
