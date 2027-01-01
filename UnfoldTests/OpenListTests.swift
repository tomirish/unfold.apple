import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// A book with its author, for the whole header.
private struct BookServer: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        guard request.url?.path().hasSuffix("/play") == true else { return try await SmallServer().send(request) }
        return HTTPResponse(status: 200, body: Data(#"{"id":"s1","libraryItemId":"b1","displayTitle":"Three Parts","displayAuthor":"Ben Example","currentTime":5000,"duration":36000,"audioTracks":[{"index":1,"duration":36000}],"chapters":[{"id":0,"start":0,"end":18000,"title":"One"},{"id":1,"start":18000,"end":36000,"title":"Two"}]}"#.utf8))
    }
}

private struct TwoMarks: BookmarkAPI {
    func bookmarks() async throws -> [Bookmark] {
        [100.0, 200].map { Bookmark(libraryItemId: "b1", time: $0, title: "Mark \(Int($0))", createdAt: 0) }
    }
    func addBookmark(to bookID: String, at time: Double, title: String) async throws -> Bookmark { throw URLError(.unsupportedURL) }
    func renameBookmark(_ bookmark: Bookmark, to title: String) async throws {}
    func deleteBookmark(_ bookmark: Bookmark) async throws {}
}

/// The player's lists: in the cover's place on a large window that stands up, a sheet elsewhere.
@MainActor
@Suite(.serialized)
struct OpenListTests {
    @Test func whichTakeTheCoversPlace() {
        func fits(_ width: CGFloat, _ height: CGFloat, _ size: DynamicTypeSize = .large) -> [PlayerPanel] {
            PlayerPanel.allCases.filter { $0.fitsCoversPlace(in: CGSize(width: width, height: height), textSize: size) }
        }
        let lists: [PlayerPanel] = [.chapters, .bookmarks, .history, .sleep, .upNext]
        // An open Duo that stands up, and an iPad.
        #expect(fits(669, 835) == lists && fits(1032, 1270) == lists && fits(669, 835, .xxxLarge) == lists)
        // On its side, a low window, and the largest text.
        #expect(fits(951, 590) == [] && fits(700, 720) == [] && fits(669, 835, .accessibility1) == [])
    }

    private func playing() async throws -> (AppModel, Player, ABSClient) {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: BookServer(), downloadStore: store) { SilentEngine() }
        await app.start()
        let player = try #require(app.player)
        await player.play("b1")
        return (app, player, try #require(app.client))
    }

    private struct Controls: View {
        let player: Player
        let client: ABSClient
        let hasSmallCover: Bool
        @Namespace private var fold

        var body: some View {
            PlayerControls(player: player, client: client, bookmarks: nil, panel: .constant(nil), compact: false,
                           smallCover: hasSmallCover ? fold : nil)
        }
    }

    /// The chapter on a line of its own, how far the book is under it, and the slider below: in a low window too.
    @Test(arguments: [(CGSize(width: 402, height: 700), false), (CGSize(width: 382, height: 600), true), (CGSize(width: 380, height: 340), true)])
    func theChapterAndTheBookHaveALineEach(size: CGSize, compact: Bool) async throws {
        let (app, player, client) = try await playing()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: PlayerControls(player: player, client: client, bookmarks: nil, panel: .constant(nil), compact: compact)
            .environment(app))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await expect(window, says: ["One", "13% · 8 h 37 min"], not: ["of book"])
        let lines = try Screen.lines(of: window)
        // The places are measured from the bottom.
        let chapter = try #require(lines.first { $0.text == "One" }).place, book = try #require(lines.first { $0.text.contains("37 min") }).place
        #expect(chapter.minY >= book.maxY - 2 && abs(chapter.minX - book.minX) < 4, "\(lines)")
        await player.stop()
    }

    /// The Mac's mini player has the chapter above its buttons, and no room for the book.
    @Test func theSliderAloneHasItsTimesAndNoMore() async throws {
        let (_, player, _) = try await playing()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        window.rootViewController = UIHostingController(rootView: ChapterSlider(player: player, hasLines: false).padding())
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await expect(window, says: ["1:23:20", "3:36:40"], not: ["One", "8 h 37 min"])
        await player.stop()
    }

    private struct TwoPlaces: View {
        let client: ABSClient
        let isSmall: Bool
        @Namespace private var places

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                if isSmall {
                    Color.clear.frame(width: 200, height: 300)
                    MovingCover(bookID: "b1", client: client, size: 50, places: places)
                } else {
                    MovingCover(bookID: "b1", client: client, size: 200, places: places)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.leading, 100)
            .background(.white)
            .ignoresSafeArea()
            .animation(.linear(duration: 2), value: isSmall)
            .environment(\.colorScheme, .light)
        }
    }

    /// At full size it would stick out on the left, and go off the screen in the player.
    @Test func theCoverShrinksOnItsWay() async throws {
        let (_, player, client) = try await playing()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 500)
        let host = UIHostingController(rootView: TwoPlaces(client: client, isSmall: false))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(500))
        let start = try left(of: window)
        #expect(start == 100, "\(start)")
        host.rootView = TwoPlaces(client: client, isSmall: true)
        var seen: [Int] = []
        let end = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < end {
            seen.append(try left(of: window))
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(seen.allSatisfy { $0 >= 98 }, "\(seen)")
        await player.stop()
    }

    /// Where the first thing begins that is not white.
    private func left(of window: UIWindow) throws -> Int {
        let width = Int(window.bounds.width), pixels = try pixels(of: window)
        return stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] < 250 }.map { $0 / 4 % width }.min() ?? width
    }

    /// The controls stand at the bottom, so with the same height nothing in them moves.
    @Test func theSmallCoverMovesNoButton() async throws {
        let (app, player, client) = try await playing()
        let heights = [false, true].map {
            UIHostingController(rootView: Controls(player: player, client: client, hasSmallCover: $0).environment(app))
                .sizeThatFits(in: CGSize(width: 640, height: 5000)).height
        }
        #expect(heights[0] == heights[1] && heights[0] > 300, "\(heights)")
        await player.stop()
    }

    private func becomes(_ wanted: Bool, _ look: () -> Bool) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(10)
        while look() != wanted, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        return look() == wanted
    }

    /// Folding makes the open list a sheet, and opening puts it back in the cover's place.
    @Test func theListIsASheetOnlyWhenFolded() async throws {
        let (app, player, client) = try await playing()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        // Near the Duo's sizes and none of them: UIKit gives a window as large as the screen the size of its scene.
        let upright = CGSize(width: 660, height: 940), small = CGSize(width: 460, height: 670)
        window.frame = CGRect(origin: .zero, size: upright)
        let host = UIHostingController(rootView: NowPlayingView(player: player, client: client, panel: .chapters).environment(app))
        host.traitOverrides.horizontalSizeClass = .regular
        host.traitOverrides.verticalSizeClass = .regular
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let isSheet = { host.presentedViewController != nil }
        window.layoutIfNeeded()
        #expect(try await becomes(false, isSheet))
        for folded in [true, false, true] {
            host.traitOverrides.horizontalSizeClass = folded ? .compact : .regular
            window.frame.size = folded ? small : upright
            #expect(window.frame.size == (folded ? small : upright))
            #expect(try await becomes(folded, isSheet), "folded \(folded)")
        }
        await player.stop()
    }

    /// In the half beside the Library's list a list takes the cover's place: a sheet would lie over both halves.
    @Test(arguments: [PlayerPanel.chapters, .bookmarks, .sleep]) func besideTheListNoSheetComesUp(panel: PlayerPanel) async throws {
        let (app, player, client) = try await playing()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        // Half of an open Duo, with room for what a phone's edges take: too low for a list over the cover elsewhere.
        window.frame = CGRect(x: 0, y: 0, width: 475, height: 760)
        let host = UIHostingController(rootView: NowPlayingView(player: player, client: client, panel: panel, isListAway: .constant(false)).environment(app))
        host.traitOverrides.horizontalSizeClass = .regular
        host.traitOverrides.verticalSizeClass = .regular
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let end = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < end {
            try #require(host.presentedViewController == nil, "a sheet over the list")
            try await Task.sleep(for: .milliseconds(20))
        }
        try await expect(window, says: [panel.title])
        await player.stop()
    }

    /// Beside the player: its rows went on behind the bar and its button, and its margin was on one side only.
    /// Where the bar's buttons are at the right edge, on an open Duo, only the list's own name and Done are above it.
    @Test func besideThePlayerTheListLiesBelowTheBar() async throws {
        let (app, player, client) = try await playing()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 940, height: 660)
        let host = UIHostingController(rootView: NowPlayingView(player: player, client: client, panel: .chapters).environment(app))
        host.traitOverrides.horizontalSizeClass = .regular
        host.traitOverrides.verticalSizeClass = .regular
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func subviews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
            view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + subviews(type, in: $0) }
        }
        #expect(try await becomes(true) { subviews(UICollectionView.self, in: window).first?.visibleCells.isEmpty == false })
        let list = try #require(subviews(UICollectionView.self, in: window).first), row = try #require(list.visibleCells.first).frame
        let bar = try #require(subviews(UINavigationBar.self, in: window).first)
        let top = list.convert(list.bounds, to: window).minY, end = bar.convert(bar.bounds, to: window).maxY
        if host.view.safeAreaInsets.left + host.view.safeAreaInsets.right == 0 {
            #expect(top >= end, "\(top), the bar ends at \(end)")
            #expect(row.minX > 0 && abs(row.minX - (list.bounds.width - row.maxX)) < 1, "\(row) in \(list.bounds.width)")
        } else {
            // The places are measured from the bottom, and the player's button has the word too.
            let name = try #require(try Screen.lines(of: window).first { $0.text == "Chapters" && $0.place.minX > 300 }).place
            #expect((0...30).contains(top - (window.bounds.height - name.minY)) && row.minX == 0, "\(top), \(row), \(name)")
        }
        await player.stop()
    }

    /// A place to go to is no button to read in the accent color: only the mark of the chapter that plays
    /// has it, and the button that adds a bookmark.
    @Test(arguments: [PlayerPanel.chapters, .bookmarks]) func theRowsOfASheetHaveTheListsOwnColor(panel: PlayerPanel) async throws {
        let (app, player, client) = try await playing()
        let marks = BookmarksModel(bookID: "b1", api: TwoMarks())
        await marks.load()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 700)
        window.rootViewController = UIHostingController(rootView: PanelView(panel: panel, player: player, client: client, bookmarks: marks) {}
            .environment(app).accent(AppColor.green.shades))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await expect(window, says: panel == .chapters ? ["One", "Two"] : ["Add a Bookmark Here", "Mark 100", "Mark 200"])
        let lines = try coloredLines(of: window)
        #expect(!lines.isEmpty && lines.count < 30, "\(lines.count) lines, \(lines.first ?? 0) to \(lines.last ?? 0)")
        #expect((lines.last ?? 0) - (lines.first ?? 0) < 30, "\(lines.first ?? 0) to \(lines.last ?? 0)")
        await player.stop()
    }

    /// Four values for each point of the window.
    private func pixels(of window: UIWindow) throws -> [UInt8] {
        let width = Int(window.bounds.width), height = Int(window.bounds.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let picture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(try #require(picture.cgImage), in: window.bounds)
        return pixels
    }

    /// The lines of points with a color in them, not only black, white and gray.
    private func coloredLines(of window: UIWindow) throws -> [Int] {
        let width = Int(window.bounds.width), pixels = try pixels(of: window)
        return (0..<Int(window.bounds.height)).filter { y in
            (0..<width).contains { x in
                let pixel = pixels[(y * width + x) * 4..<(y * width + x) * 4 + 3]
                return pixel.max()! - pixel.min()! > 60
            }
        }
    }
}
