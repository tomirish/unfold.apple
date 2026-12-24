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
        private var statsCount = 0
        private var asked: Set<String> = []
        private let days: Int, books: Int
        var covers: Int { lock.withLock { asked.count { $0.contains("/f") } } }

        var statsAsked: Int { lock.withLock { statsCount } }

        init(days: Int, books: Int) {
            self.days = days
            self.books = books
        }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let path = request.url?.path() ?? ""
            func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
            if path.hasSuffix("/listening-stats") {
                lock.withLock { statsCount += 1 }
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

    /// Asked again until it answers yes, or for ten seconds.
    private func wait(until done: () throws -> Bool) async throws -> Bool {
        for _ in 0..<100 {
            if try done() { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// The page's picture once the book lies open and nothing on it moves.
    private func settled(_ window: UIWindow) async throws -> UIImage {
        var last: Data?, same = 0
        let isStill = try await wait {
            let now = picture(window), data = now.pngData()
            same = try data == last && longestGap(now) != nil ? same + 1 : 0
            last = data
            return same == 4
        }
        try #require(isStill, "the page never stood still")
        return picture(window)
    }

    /// The page's picture, and the finished books' covers it asked for.
    private func page(days: Int, books: Int, width: CGFloat) async throws -> (picture: UIImage, covers: Int) {
        let server = ListeningServer(days: days, books: books)
        let window = try await open(server, width: width)
        defer { window.isHidden = true }
        let picture = try await settled(window)
        let pictures = FileManager.default.temporaryDirectory.appending(path: "Unfold pictures")
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try picture.pngData()?.write(to: pictures.appending(path: "stats-\(Int(width))-\(days)-days-\(books)-books.png"))
        return (picture, server.covers)
    }

    /// Four bytes for each pixel: red, green, blue and alpha.
    private func pixels(_ picture: UIImage) throws -> (bytes: [UInt8], width: Int, height: Int) {
        let image = try #require(picture.cgImage), width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (bytes, width, height)
    }

    /// How many points have the full accent, a deep blue: the closed book's cover is all of it.
    private func accent(_ picture: UIImage) throws -> Int {
        let bytes = try pixels(picture).bytes
        return stride(from: 0, to: bytes.count, by: 4).count { Int(bytes[$0 + 2]) - Int(bytes[$0]) > 125 }
    }

    /// How much shorter than its neighbour a half of the page is: the longest stretch with nothing in it, in
    /// points. Nil while there is no page yet.
    private func longestGap(_ picture: UIImage) throws -> Int? {
        let (pixels, width, height) = try self.pixels(picture)
        func isPage(_ x: Int, _ y: Int) -> Bool { (0..<3).allSatisfy { pixels[(y * width + x) * 4 + $0] == pixels[$0] } }
        let halves = [40..<(width / 2 - 40), (width / 2 + 40)..<(width - 40)].map { half in
            (0..<height).map { y in half.contains { !isPage($0, y) } }
        }
        let rows = (0..<height).filter { halves[0][$0] || halves[1][$0] }
        guard let top = rows.first, let bottom = rows.last, bottom - top > 300 else { return nil }
        var worst = 0
        for half in halves {
            var empty = 0
            for y in top...bottom {
                empty = half[y] ? 0 : empty + 1
                worst = max(worst, empty)
            }
        }
        return worst
    }

    @Test(arguments: [0, 1, 7, 90], [340, 40, 4]) func noHalfOfAWidePageIsLeftEmpty(books: Int, days: Int) async throws {
        let gap = try #require(try longestGap(try await page(days: days, books: books, width: 900).picture))
        // The room beside a title is about 60 high.
        #expect(gap < 100, "\(gap)")
    }

    @Test func theStripAsksForTheCoversInSightAndNoMore() async throws {
        #expect(try await page(days: 340, books: 7, width: 390).covers == 7)
        #expect((5...20).contains(try await page(days: 340, books: 90, width: 390).covers))
    }

    /// It opens with the page and then lies still; a pull to refresh leaves it open.
    @Test func theBookOpensWithThePageAndNotAfterARefresh() async throws {
        let server = ListeningServer(days: 340, books: 1)
        let window = try await open(server, width: 390)
        defer { window.isHidden = true }
        #expect(try await wait { try accent(picture(window)) > 45_000 }, "the book was never closed")
        let lies = try await settled(window), open = lies.pngData()
        #expect(try accent(lies) < 35_000)

        func refresher(_ view: UIView) -> UIRefreshControl? {
            (view as? UIScrollView)?.refreshControl ?? view.subviews.lazy.compactMap(refresher).first
        }
        let asked = server.statsAsked
        try #require(refresher(window)).sendActions(for: .valueChanged)
        #expect(try await wait { server.statsAsked == asked + 1 })
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(100))
            #expect(picture(window).pngData() == open)
        }
    }

    @Test func aRowHasAsManyCoversAsFit() {
        #expect(CoverWall.perRow(in: 326, atLeast: 68) == 4)
        #expect(CoverWall.perRow(in: 836, atLeast: 68) == 10)
        #expect(CoverWall.perRow(in: 68, atLeast: 68) == 1)
        #expect(CoverWall.perRow(in: 0, atLeast: 120) == 1)
    }
}
