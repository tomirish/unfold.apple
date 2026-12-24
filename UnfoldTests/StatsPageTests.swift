import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// The listening page of someone who finished many books, or none, drawn as tall as it is.
@MainActor
@Suite(.serialized)
struct StatsPageTests {
    /// This many days of listening up to today, and this many books finished today.
    private final class ListeningServer: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var asked: Set<String> = []
        private let days: Int, books: Int
        var covers: Int { lock.withLock { asked.count { $0.contains("/f") } } }

        init(days: Int, books: Int) {
            self.days = days
            self.books = books
        }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let path = request.url?.path() ?? ""
            func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
            if path.hasSuffix("/listening-stats") {
                let today = CalendarDay(Date(), in: .current)
                let heard = (0..<days).map { #""\#(today.adding(-$0).key)":\#(600 + $0 % 7 * 900)"# }.joined(separator: ",")
                let items = (0..<5).map { #""b\#($0)":{"id":"b\#($0)","timeListening":\#(9000 - $0 * 1000),"mediaMetadata":{"title":"Book \#($0)","authors":[{"name":"An Author"}]}}"# }
                return ok(#"{"totalTime":\#(days * 3000),"today":600,"days":{\#(heard)},"items":{\#(items.joined(separator: ","))}}"#)
            }
            if path == "/api/me" {
                let now = Int(Date().timeIntervalSince1970 * 1000)
                let rows = (0..<books).map { #"{"libraryItemId":"f\#($0)","isFinished":true,"currentTime":9,"duration":9,"finishedAt":\#(now - $0),"lastUpdate":\#(now)}"# }
                return ok(#"{"mediaProgress":[\#(rows.joined(separator: ","))]}"#)
            }
            if path.hasSuffix("/cover") { lock.withLock { _ = asked.insert(path) } }
            return HTTPResponse(status: 404, body: Data())
        }
    }

    private func open(_ server: ListeningServer, width: CGFloat) async throws -> UIWindow {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)")
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: DownloadStore(root: folder)) { SilentEngine() }
        CoverStore.shared.empty()
        await app.start()
        let client = try #require(app.client), library = try #require(app.library)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 3800)
        window.overrideUserInterfaceStyle = .light
        let host = UIHostingController(rootView: StatsView(client: client, library: library).environment(app))
        host.traitOverrides.preferredContentSizeCategory = .large
        window.rootViewController = host
        window.isHidden = false
        return window
    }

    /// A point to a pixel.
    private func picture(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Taller than the screen: the layers are drawn, for a picture of the screen would be empty.
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { window.layer.render(in: $0.cgContext) }
    }

    /// The page's picture once it stands still.
    private func page(days: Int, books: Int, width: CGFloat) async throws -> UIImage {
        let window = try await open(ListeningServer(days: days, books: books), width: width)
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(2.5))
        let picture = picture(window)
        let pictures = FileManager.default.temporaryDirectory.appending(path: "Unfold pictures")
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try picture.pngData()?.write(to: pictures.appending(path: "stats-\(Int(width))-\(days)-days-\(books)-books.png"))
        return picture
    }

    /// How much shorter than its neighbour a half of the page is: the longest stretch with nothing in it,
    /// as a share of the page down to its end.
    private func emptyShare(_ picture: UIImage) throws -> Double {
        let image = try #require(picture.cgImage), width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        func isPage(_ x: Int, _ y: Int) -> Bool { (0..<3).allSatisfy { pixels[(y * width + x) * 4 + $0] == pixels[$0] } }
        let halves = [40..<(width / 2 - 40), (width / 2 + 40)..<(width - 40)].map { half in
            (0..<height).map { y in half.contains { !isPage($0, y) } }
        }
        let rows = (0..<height).filter { halves[0][$0] || halves[1][$0] }
        let top = try #require(rows.first), bottom = try #require(rows.last)
        try #require(bottom - top > 300, "there is no page")
        var worst = 0.0
        for half in halves {
            var empty = 0
            for y in top...bottom {
                empty = half[y] ? 0 : empty + 1
                worst = max(worst, Double(empty) / Double(max(y - top, 200)))
            }
        }
        return worst
    }

    @Test(arguments: [0, 1, 7, 90], [340, 40, 4]) func noHalfOfAWidePageIsLeftEmpty(books: Int, days: Int) async throws {
        let share = try emptyShare(try await page(days: days, books: books, width: 900))
        #expect(share < 0.15, "\(share)")
    }

    @Test func onlyTwoRowsOfFinishedBooksUntilAskedForMore() async throws {
        #expect(CoverWall.shown(of: 90, perRow: 4, all: false) == 8 && CoverWall.shown(of: 90, perRow: 10, all: false) == 20)
        #expect(CoverWall.shown(of: 7, perRow: 4, all: false) == 7 && CoverWall.shown(of: 90, perRow: 4, all: true) == 90)
        // The page keeps to it. How many it asks for depends on its margins and on its first guess, so only
        // the most there can be is checked: two rows as wide as the window.
        for width in [900.0, 390] {
            let server = ListeningServer(days: 340, books: 90)
            let window = try await open(server, width: width)
            defer { window.isHidden = true }
            let covers = try await countAtRest(server)
            #expect(covers > 0 && covers <= 2 * CoverWall.perRow(in: width, atLeast: 68), "\(covers) covers, \(width) wide")
        }
    }

    /// The covers asked for, once there are some and no more come for a second. Ten seconds at most.
    private func countAtRest(_ server: ListeningServer) async throws -> Int {
        var count = 0, unchanged = 0
        for _ in 0..<100 where unchanged < 10 {
            try await Task.sleep(for: .milliseconds(100))
            unchanged = server.covers == count && count > 0 ? unchanged + 1 : 0
            count = server.covers
        }
        return count
    }

    /// Opened, the bars are a wave and then stand still; a pull to refresh plays it once more.
    @Test func theBarsMoveWhenOpenedAndAfterARefreshOnly() async throws {
        let window = try await open(ListeningServer(days: 340, books: 1), width: 390)
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(0.5))
        let wave = picture(window).pngData()
        try await Task.sleep(for: .seconds(2.5))
        let days = picture(window).pngData()
        #expect(wave != days)
        try await Task.sleep(for: .seconds(1))
        #expect(picture(window).pngData() == days)

        func refresher(_ view: UIView) -> UIRefreshControl? {
            (view as? UIScrollView)?.refreshControl ?? view.subviews.lazy.compactMap(refresher).first
        }
        try #require(refresher(window)).sendActions(for: .valueChanged)
        var moved = false
        for _ in 0..<12 {
            try await Task.sleep(for: .seconds(0.1))
            if picture(window).pngData() != days { moved = true }
        }
        #expect(moved)
        try await Task.sleep(for: .seconds(3))
        #expect(picture(window).pngData() == days)
    }

    @Test func aRowHasAsManyCoversAsFit() {
        #expect(CoverWall.perRow(in: 326, atLeast: 68) == 4)
        #expect(CoverWall.perRow(in: 836, atLeast: 68) == 10)
        #expect(CoverWall.perRow(in: 68, atLeast: 68) == 1)
        #expect(CoverWall.perRow(in: 0, atLeast: 120) == 1)
    }
}
