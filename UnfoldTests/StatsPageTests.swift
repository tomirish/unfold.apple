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

    /// The page's picture, a point to a pixel, and the finished books' covers it asked for.
    private func page(days: Int, books: Int, width: CGFloat, waitingFor covers: Int = 0) async throws -> (picture: UIImage, covers: Int) {
        let server = ListeningServer(days: days, books: books)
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
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(2))
        // A busy Mac takes longer. The second after that shows whether the page asks for more than it should.
        if server.covers < covers {
            for _ in 0..<100 where server.covers < covers { try await Task.sleep(for: .milliseconds(100)) }
            try await Task.sleep(for: .seconds(1))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Taller than the screen: the layers are drawn, for a picture of the screen would be empty.
        let picture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { window.layer.render(in: $0.cgContext) }
        let pictures = FileManager.default.temporaryDirectory.appending(path: "Unfold pictures")
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try picture.pngData()?.write(to: pictures.appending(path: "stats-\(Int(width))-\(days)-days-\(books)-books.png"))
        return (picture, server.covers)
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
        let share = try emptyShare(try await page(days: days, books: books, width: 900).picture)
        #expect(share < 0.15, "\(share)")
    }

    @Test func onlyTwoRowsOfFinishedBooksUntilAskedForMore() async throws {
        #expect(try await page(days: 340, books: 90, width: 900, waitingFor: 20).covers == 20)
        #expect(try await page(days: 340, books: 90, width: 390, waitingFor: 8).covers == 8)
        #expect(try await page(days: 340, books: 7, width: 390, waitingFor: 7).covers == 7)
    }

    @Test func aRowHasAsManyCoversAsFit() {
        #expect(CoverWall.perRow(in: 326, atLeast: 68) == 4)
        #expect(CoverWall.perRow(in: 836, atLeast: 68) == 10)
        #expect(CoverWall.perRow(in: 68, atLeast: 68) == 1)
        #expect(CoverWall.perRow(in: 0, atLeast: 120) == 1)
    }
}
