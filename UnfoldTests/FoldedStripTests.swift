import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// The strips on a screen, told by the colors of its covers: each is of one color of its own.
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

    @Observable final class Page { var width: CGFloat = 402 }
    private struct Resized: View {
        let page: Page
        let strip: (CGFloat) -> AnyView
        var body: some View { strip(page.width).frame(maxWidth: .infinity, alignment: .leading) }
    }

    private var client: ABSClient {
        ABSClient(server: person().server, keeper: TokenKeeper(store: InMemorySecretStore(person()), transport: server), transport: server)
    }

    /// A series' strip on a page this wide, with the 16 points an iPhone has at each side.
    private func strip(_ ids: [String], next: Int, place: StripPlace, width: CGFloat = 402, tap: @escaping (String) -> Void = { _ in }) -> AnyView {
        let strip = SlidingStrip(count: ids.count, width: width - 32)
        return AnyView(VStack(spacing: 0) {
            SlidingStripView(bookIDs: ids, client: client, next: next, strip: strip, margin: 16, place: place, tap: tap).frame(height: strip.height)
            Spacer(minLength: 0)
        }
        .frame(width: width)
        .ignoresSafeArea())
    }

    private func show(_ page: AnyView) throws -> (UIWindow, UIHostingController<AnyView>) {
        CoverStore.shared.empty()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), host = UIHostingController(rootView: page)
        // Without the room a Duo keeps free at its side.
        host.safeAreaRegions = []
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 300)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        return (window, host)
    }

    private func scroll(_ window: UIWindow) throws -> UIScrollView {
        func all(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return try #require(all(window).first)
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
    private func shows(_ channel: Int, _ window: UIWindow, x: CGFloat, y: CGFloat = 80) async -> Bool {
        for _ in 0..<200 {
            let color = color(window, x, y)
            if color[channel] > 100, color.enumerated().allSatisfy({ $0.offset == channel || $0.element < 40 }) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// Red covers with one or more of another color among them.
    private func reds(_ count: Int, but others: [Int: String]) -> [String] { (0..<count).map { "\(others[$0] ?? "r")\($0)" } }

    @Test func itOpensAtTheNextBookFromItsFirstFrame() async throws {
        let (window, _) = try show(strip(reds(22, but: [21: "g"]), next: 21, place: StripPlace()))
        defer { window.isHidden = true }
        #expect(try scroll(window).contentOffset.x == 1332, "before anything was drawn")
        // Flat at the right of the page, 148 of 370 points, and folded covers up to the edge of the screen.
        #expect(await shows(1, window, x: 242))
        #expect(await shows(1, window, x: 382))
        #expect(await shows(0, window, x: 234))
        #expect(await shows(0, window, x: 2))
        // The open one is in its own color, the folded ones are shaded.
        #expect(color(window, 300, 80) == [0, 255, 0] && color(window, 200, 80)[0] < 250)
        #expect(try scroll(window).contentOffset.x == 1332)
    }

    @Test func theCoverItIsSentToLiesOpen() async throws {
        let place = StripPlace()
        let (window, _) = try show(strip(reds(22, but: [3: "g", 4: "b"]), next: 21, place: place))
        defer { window.isHidden = true }
        #expect(await shows(0, window, x: 300))
        place.go(to: 3, glides: true)
        // A seventh of the way from the left of the page to the right: 47.7 to 195.7, and the next one folded.
        #expect(await shows(1, window, x: 52))
        #expect(await shows(1, window, x: 191))
        #expect(await shows(0, window, x: 43))
        #expect(await shows(2, window, x: 200))
        #expect(await shows(2, window, x: 265))
        #expect(await shows(0, window, x: 274))
        #expect(place.open == 3)
        place.go(to: 3.5, glides: false)
        // Half way both are half open: 111 points each.
        #expect(await shows(1, window, x: 20))
        #expect(await shows(1, window, x: 122))
        #expect(await shows(2, window, x: 132))
        #expect(await shows(2, window, x: 233))
    }

    @Test func itFollowsTheNextBookUntilItWasMoved() async throws {
        let ids = reds(22, but: [:]), place = StripPlace(), fold = 1332.0 / 21
        let (window, host) = try show(strip(ids, next: 4, place: place))
        defer { window.isHidden = true }
        let scroll = try scroll(window)
        func isAt(_ book: Double) async throws -> Bool { try await becomes { abs(scroll.contentOffset.x - book * fold) < 0.5 } }
        #expect(try await isAt(4))
        host.rootView = strip(ids, next: 5, place: place)
        #expect(try await isAt(5))
        #expect(place.open == nil)
        place.go(to: 9, glides: false)
        #expect(try await isAt(9))
        host.rootView = strip(ids, next: 6, place: place)
        window.layoutIfNeeded()
        CATransaction.flush()
        #expect(abs(scroll.contentOffset.x - 9 * fold) < 0.5)
        // Another size, as when a Duo is opened: the same book.
        window.frame.size.width = 700
        host.rootView = strip(ids, next: 6, place: place, width: 700)
        #expect(try await becomes { abs(scroll.contentOffset.x - (21.0 * 110 + 220 - 668) * 9 / 21) < 0.5 })
        #expect(place.open == 9)
    }

    /// SwiftUI sometimes drops the place the strip is sent to while the page changes size.
    @Test func aStripThatStoppedACoverOffGoesBack() async throws {
        let place = StripPlace(), fold = 1332.0 / 21
        let (window, _) = try show(strip(reds(22, but: [:]), next: 20, place: place))
        defer { window.isHidden = true }
        let scroll = try scroll(window)
        func isAt(_ book: Double) async throws -> Bool { try await becomes { abs(scroll.contentOffset.x - book * fold) < 0.5 } }
        #expect(try await isAt(20))
        scroll.contentOffset.x = 21 * fold
        #expect(try await isAt(20))
        #expect(place.open == nil)
        // Where it was sent, also between two books, and not to the next one.
        for chosen in [9, 4.5] {
            place.go(to: chosen, glides: false)
            #expect(try await isAt(chosen))
            scroll.contentOffset.x = (chosen + 1) * fold
            #expect(try await isAt(chosen))
        }
    }

    /// Beside a list that is put away the page grows in an animation, and at the last book the old strip has
    /// no room for the new place.
    @Test(arguments: [20, 21], [false, true]) func aBookNearTheEndStaysOpenInAPageOfAnotherSize(book: Int, animated: Bool) async throws {
        let ids = reds(22, but: [:]), page = Page(), place = StripPlace()
        let (window, _) = try show(AnyView(Resized(page: page) { width in strip(ids, next: book, place: place, width: width) }))
        defer { window.isHidden = true }
        window.frame.size.width = 700
        let scroll = try scroll(window)
        for width in [700.0, 402, 560, 402, 700] as [CGFloat] {
            withAnimation(animated ? .smooth : nil) { page.width = width }
            let there = SlidingStrip(count: 22, width: width - 32).offset(at: CGFloat(book))
            #expect(try await becomes { abs(scroll.bounds.width - width) < 0.5 && abs(scroll.contentOffset.x - there) < 0.5 },
                    "\(width): \(scroll.contentOffset.x) of \(there)")
        }
    }

    @Test func aSeriesThatFitsStaysWhereItIsAndUnfoldsInPlace() async throws {
        let place = StripPlace()
        let (window, _) = try show(strip(["r", "g", "b"], next: 1, place: place))
        defer { window.isHidden = true }
        // 111, 148 and 111 points.
        #expect(await shows(0, window, x: 122))
        #expect(await shows(1, window, x: 131))
        #expect(await shows(1, window, x: 270))
        #expect(await shows(2, window, x: 280))
        let scroll = try scroll(window)
        #expect(scroll.contentSize.width <= 402 && !scroll.isScrollEnabled)
        place.go(to: 2, glides: true)
        #expect(await shows(1, window, x: 233))
        #expect(await shows(2, window, x: 243))
        #expect(await shows(2, window, x: 382))
        #expect(scroll.contentOffset.x == 0)
    }

    @Test func aBookWithoutACoverKeepsItsPlace() async throws {
        let (window, _) = try show(strip(["r1", "none", "b1"], next: 1, place: StripPlace()))
        defer { window.isHidden = true }
        #expect(await shows(0, window, x: 60))
        #expect(await shows(2, window, x: 330))
        let empty = color(window, 150, 30)
        #expect(empty.max()! - empty.min()! < 12 && empty.max()! < 250, "\(empty)")
    }

    @Test func aLongSeriesAsksOnlyForTheCoversNearTheScreen() async throws {
        let (window, _) = try show(strip(reds(60, but: [:]), next: 30, place: StripPlace()))
        defer { window.isHidden = true }
        #expect(await shows(0, window, x: 5))
        #expect(await shows(0, window, x: 200))
        #expect(await shows(0, window, x: 395))
        #expect((5...16).contains(server.asked), "\(server.asked)")
    }

    @Test func theEvenStripAsksOnlyForWhatIsOnTheScreen() async throws {
        let (window, _) = try show(AnyView(VStack(spacing: 0) {
            FoldedStripView(bookIDs: (0..<90).map { "r\($0)" }, client: client)
            Spacer(minLength: 0)
        }.ignoresSafeArea()))
        defer { window.isHidden = true }
        #expect(await shows(0, window, x: 30, y: 40))
        #expect(await shows(0, window, x: 360, y: 40))
        #expect((7...20).contains(server.asked), "\(server.asked)")
    }
}
