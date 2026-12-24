import SwiftUI
import Testing
import UIKit
import Vision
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
            return HTTPResponse(status: path.contains("/session/") ? 200 : 404, body: Data("{}".utf8))
        }
    }
}

/// The words that can be read in a window.
@MainActor func wordsSeen(on window: UIWindow) throws -> String {
    let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    let reading = VNRecognizeTextRequest()
    reading.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: try #require(picture.cgImage)).perform([reading])
    return (reading.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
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

    /// Lays a page out in a window, and answers with the words that can be read on it.
    private func words(in page: some View, of app: AppModel) async throws -> String {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: page.environment(app))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        return try wordsSeen(on: window)
    }

    private func panel(_ app: AppModel) throws -> some View {
        PanelView(panel: .upNext, player: try #require(app.player), client: try #require(app.client), bookmarks: nil) {}
    }

    @Test func theSeriesFollowsAndAPickGoesFirst() async throws {
        let (app, upNext, _) = try await open()
        #expect(upNext.books.map(\.id) == ["n2", "n3", "n4"] && upNext.picked.isEmpty)
        var seen = try await words(in: try panel(app), of: app)
        #expect(seen.contains("Book n2") && !seen.contains("Your Picks"), "\(seen)")
        await upNext.add(["alone"])
        #expect(server.picked == ["alone"] && upNext.books.first?.id == "alone")
        seen = try await words(in: try panel(app), of: app)
        #expect(seen.contains("Book alone") && seen.contains("Your Picks") && seen.contains("Book n2"), "\(seen)")
        await upNext.remove(["alone"])
        #expect(server.picked.isEmpty && upNext.books.count == 3)
    }

    @Test func withTheSeriesOffThereIsNothing() async throws {
        let (app, upNext, _) = try await open()
        defer { upNext.continuesSeries = true }
        upNext.continuesSeries = false
        #expect(upNext.books.isEmpty)
        #expect(try await words(in: try panel(app), of: app).contains("Nothing Up Next"))
    }

    @Test func withNoConnectionItSaysWhy() async throws {
        let (app, upNext, _) = try await open()
        server.loseSignal()
        await upNext.add(["alone"])
        #expect(upNext.problem == ABSError.offline.message && upNext.books.map(\.id) == ["n2", "n3", "n4"])
        #expect(try await words(in: try panel(app), of: app).contains("reach the server"))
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
        let seen = try await words(in: NavigationStack { DownloadsView() }, of: app)
        #expect(seen.contains("this account") && seen.contains("No Downloads"), "\(seen)")
    }
}
