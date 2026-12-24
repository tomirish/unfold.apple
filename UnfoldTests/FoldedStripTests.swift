import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// The strip on a screen, told by the colors of its covers: each is of one color of its own.
@MainActor
@Suite(.serialized)
struct FoldedStripViewTests {
    private final class CoverServer: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var paths: Set<String> = []
        var asked: Int { lock.withLock { paths.count } }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let id = request.url?.path().split(separator: "/").dropLast().last.map(String.init) ?? ""
            lock.withLock { _ = paths.insert(id) }
            guard let color = FoldedStripViewTests.colors[String(id.prefix(1))] else { return HTTPResponse(status: 404, body: Data()) }
            // Twice as wide as high: a cover fills its square.
            return HTTPResponse(status: 200, body: UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).pngData {
                color.setFill()
                $0.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
            })
        }
    }

    private nonisolated static let colors: [String: UIColor] = ["r": .init(red: 1, green: 0, blue: 0, alpha: 1), "g": .init(red: 0, green: 1, blue: 0, alpha: 1), "b": .init(red: 0, green: 0, blue: 1, alpha: 1)]
    private let server = CoverServer()

    private func strip(_ ids: [String], open: Int?) -> AnyView {
        let client = ABSClient(server: person().server, keeper: TokenKeeper(store: InMemorySecretStore(person()), transport: server), transport: server)
        return AnyView(VStack(spacing: 0) {
            FoldedStripView(bookIDs: ids, client: client, open: open)
            Spacer(minLength: 0)
        }
        .frame(width: 370)
        .ignoresSafeArea())
    }

    private func show(_ ids: [String], open: Int?) throws -> (UIWindow, UIHostingController<AnyView>) {
        CoverStore.shared.empty()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), host = UIHostingController(rootView: strip(ids, open: open))
        window.frame = CGRect(x: 0, y: 0, width: 370, height: 300)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.isHidden = false
        return (window, host)
    }

    /// Red, green and blue at a point, from 0 to 255.
    private func color(_ window: UIWindow, _ x: CGFloat, _ y: CGFloat) -> [Int] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { window.layer.render(in: $0.cgContext) }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: -x, y: y - 299)
        context.draw(picture.cgImage!, in: window.bounds)
        return pixel.prefix(3).map(Int.init)
    }

    /// Waits until a point is mostly red (0), green (1) or blue (2), for ten seconds at most.
    private func becomes(_ channel: Int, _ window: UIWindow, x: CGFloat, y: CGFloat = 80) async -> Bool {
        for _ in 0..<200 {
            let color = color(window, x, y)
            if color[channel] > 100, color.enumerated().allSatisfy({ $0.offset == channel || $0.element < 40 }) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    @Test func theCurrentBookLiesOpenBetweenTheOthers() async throws {
        let ids = ["r1", "r2", "g", "b1", "b2", "b3"]
        let (window, host) = try show(ids, open: 2)
        defer { window.isHidden = true }
        // As in the drawing: red to 67, green to 215, blue to the end.
        #expect(await becomes(0, window, x: 60))
        #expect(await becomes(1, window, x: 75))
        #expect(await becomes(1, window, x: 208))
        #expect(await becomes(2, window, x: 222))
        #expect(await becomes(2, window, x: 362))
        // Flat and in its own color, from the top. The folded ones hang and are shaded.
        #expect(color(window, 141, 3) == [0, 255, 0] && color(window, 217, 3).min()! > 100 && color(window, 260, 80)[2] < 250)
        host.rootView = strip(ids, open: 3)
        #expect(await becomes(1, window, x: 85))
        #expect(await becomes(2, window, x: 110))
        #expect(await becomes(2, window, x: 240))
    }

    @Test func aBookWithoutACoverKeepsItsPlace() async throws {
        let (window, _) = try show(["r1", "none", "b1"], open: 1)
        defer { window.isHidden = true }
        #expect(await becomes(0, window, x: 20))
        #expect(await becomes(2, window, x: 220))
        let empty = color(window, 60, 20)
        #expect(empty.max()! - empty.min()! < 12 && empty.max()! < 250, "\(empty)")
    }

    @Test func aLongStripAsksOnlyForWhatIsOnTheScreen() async throws {
        let (window, _) = try show((0..<90).map { "r\($0)" }, open: nil)
        defer { window.isHidden = true }
        #expect(await becomes(0, window, x: 30, y: 40))
        #expect(await becomes(0, window, x: 360, y: 40))
        #expect((7...20).contains(server.asked), "\(server.asked)")
    }
}
