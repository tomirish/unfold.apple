import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// A book with two chapters, or with none.
private struct OneBookServer: HTTPTransport {
    let hasChapters: Bool

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        guard request.url?.path().hasSuffix("/play") == true else { return try await SmallServer().send(request) }
        let chapters = hasChapters ? #"{"id":0,"start":0,"end":18000,"title":"Harbor"},{"id":1,"start":18000,"end":36000,"title":"Lantern"}"# : ""
        return HTTPResponse(status: 200, body: Data(#"{"id":"s1","libraryItemId":"b1","displayTitle":"Three Parts","currentTime":5000,"duration":36000,"audioTracks":[{"index":1,"duration":36000}],"chapters":[\#(chapters)]}"#.utf8))
    }
}

/// What a player's list is, for a page that has nothing else of the player.
@MainActor @Observable private final class OpenPanel {
    var panel: PlayerPanel?
    var isOpening = true
    @ObservationIgnored var hasAppeared = false
    /// Each list the page was drawn with.
    @ObservationIgnored var drawn: [PlayerPanel?] = []
}

private struct WidePage: View {
    @Bindable var open: OpenPanel

    var body: some View {
        let _ = open.drawn.append(open.panel)
        Text(open.panel?.title ?? "None").modifier(KeptList(panel: $open.panel, isOpening: $open.isOpening) { _ in true })
            .onAppear { open.hasAppeared = true }
    }
}

/// The wide player comes back with the list it was left with.
@MainActor
@Suite(.serialized)
struct KeptListTests {
    private let defaults = UserDefaults(suiteName: "unfold-kept-list-\(UUID().uuidString)")!
    private var kept: String? { defaults.string(forKey: KeptList.key) }
    /// Near the Duo's sizes and none of them: a window as large as the screen gets the size of its scene from UIKit,
    /// and then these would depend on how the simulator stands.
    private nonisolated static let wide = CGSize(width: 940, height: 660), upright = CGSize(width: 660, height: 940), folded = CGSize(width: 460, height: 670)

    @Test func whichListsAreKept() {
        #expect(PlayerPanel.allCases.filter(\.isKept) == [.chapters, .bookmarks, .history, .upNext])
        // Opened, changed for another, closed.
        #expect(PlayerPanel.kept(nil, from: nil, to: .chapters) == .chapters)
        #expect(PlayerPanel.kept(.chapters, from: .chapters, to: .bookmarks) == .bookmarks)
        #expect(PlayerPanel.kept(.chapters, from: .chapters, to: nil) == nil)
        // The sleep timer and the details come and go.
        for panel in [PlayerPanel.sleep, .details] {
            #expect(PlayerPanel.kept(.chapters, from: .chapters, to: panel) == .chapters)
            #expect(PlayerPanel.kept(.chapters, from: panel, to: nil) == .chapters)
            #expect(PlayerPanel.kept(nil, from: nil, to: panel) == nil)
        }
    }

    /// The Mac's player begins with the chapters beside it. Once closed they stay closed.
    @Test func theMacBeginsWithTheChaptersOnce() {
        KeptList.beginWithChapters(in: defaults)
        #expect(kept == "chapters")
        defaults.removeObject(forKey: KeptList.key)
        KeptList.beginWithChapters(in: defaults)
        #expect(kept == nil)
    }

    private func window(_ page: some View, size: CGSize) throws -> (UIWindow, UIViewController) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: page.defaultAppStorage(defaults))
        host.traitOverrides.horizontalSizeClass = size == Self.folded ? .compact : .regular
        host.traitOverrides.verticalSizeClass = .regular
        window.rootViewController = host
        window.makeKeyAndVisible()
        try #require(window.frame.size == size)
        return (window, host)
    }

    /// Each window is the player opened anew.
    @Test func itComesBackUntilItIsClosed() async throws {
        let first = OpenPanel()
        let (window1, _) = try window(WidePage(open: first), size: Self.wide)
        #expect(try await becomes { !first.isOpening })
        #expect(first.panel == nil && kept == nil)
        first.panel = .upNext
        #expect(try await becomes { kept == "upNext" })
        window1.isHidden = true

        let second = OpenPanel()
        let (window2, _) = try window(WidePage(open: second), size: Self.wide)
        #expect(try await becomes { second.panel == .upNext })
        second.panel = nil
        #expect(try await becomes { kept == nil })
        window2.isHidden = true

        let third = OpenPanel()
        let (window3, _) = try window(WidePage(open: third), size: Self.wide)
        defer { window3.isHidden = true }
        #expect(try await becomes { !third.isOpening })
        #expect(third.panel == nil)
    }

    @Test func aListOpenedByItsOwnButtonWins() async throws {
        defaults.set("chapters", forKey: KeptList.key)
        let open = OpenPanel()
        open.panel = .bookmarks
        let (window, _) = try window(WidePage(open: open), size: Self.wide)
        defer { window.isHidden = true }
        #expect(try await becomes { kept == "bookmarks" })
        #expect(!open.drawn.contains(.chapters) && open.panel == .bookmarks)
    }

    @Test func aPlayerThatWasOpenBringsNothingBack() async throws {
        defaults.set("chapters", forKey: KeptList.key)
        let open = OpenPanel()
        open.isOpening = false
        let (window, _) = try window(WidePage(open: open), size: Self.wide)
        defer { window.isHidden = true }
        #expect(try await becomes { open.hasAppeared })
        // Something to wait for: this comes after what the page made of its first look.
        open.panel = .sleep
        #expect(try await becomes { open.drawn.contains(.sleep) })
        #expect(!open.drawn.contains(.chapters) && kept == "chapters")
    }

    // MARK: The player itself

    private func playing(hasChapters: Bool = true) async throws -> (AppModel, Player, ABSClient) {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: OneBookServer(hasChapters: hasChapters), downloadStore: store) { SilentEngine() }
        await app.start()
        let player = try #require(app.player)
        await player.play("b1")
        return (app, player, try #require(app.client))
    }

    /// Lantern is the chapter that does not play: only the list has its name.
    /// Over the tabs the player is drawn without a size first.
    @Test(arguments: [false, true]) func theWidePlayerHasItsListAtOnce(startsWithoutSize: Bool) async throws {
        defaults.set("chapters", forKey: KeptList.key)
        let (app, player, client) = try await playing()
        let (window, host) = try window(NowPlayingView(player: player, client: client).environment(app), size: startsWithoutSize ? .zero : Self.wide)
        defer { window.isHidden = true }
        if startsWithoutSize {
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            window.frame.size = Self.wide
        }
        // The very first picture has it, and not on its way in.
        let screen = try Screen(window)
        #expect(screen.says("Lantern") && screen.says("Up Next"), "\(screen.text)")
        // With its name and a way to close it, as in a sheet.
        try await expect(window, says: ["Up Next", "Lantern", "Chapters", "Done"])
        #expect(kept == "chapters")
        await player.stop()
    }

    @Test(arguments: [upright, folded]) func noOtherPlayerHasIt(size: CGSize) async throws {
        defaults.set("chapters", forKey: KeptList.key)
        let (app, player, client) = try await playing()
        let (window, host) = try window(NowPlayingView(player: player, client: client).environment(app), size: size)
        defer { window.isHidden = true }
        try await expect(window, says: ["Up Next"], not: ["Lantern"])
        #expect(host.presentedViewController == nil && kept == "chapters")
        await player.stop()
    }

    @Test(arguments: [PlayerPanel.chapters, .history]) func aBookWithoutTheListHasNoEmptyOne(list: PlayerPanel) async throws {
        defaults.set(list.rawValue, forKey: KeptList.key)
        let (app, player, client) = try await playing(hasChapters: false)
        #expect(player.history?.lines == [])
        let (window, _) = try window(NowPlayingView(player: player, client: client).environment(app), size: Self.wide)
        defer { window.isHidden = true }
        try await expect(window, says: ["Up Next"], not: ["No Chapters", "No History Yet"])
        #expect(kept == list.rawValue)
        await player.stop()
    }

    private static func hasButtonsOnTop() -> Bool {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return window.map { $0.safeAreaInsets.left + $0.safeAreaInsets.right == 0 } ?? true
    }

    /// The bar has no background: at the largest text the title went up behind its buttons.
    @Test(.enabled("A Duo has its buttons at the side, and nothing goes up behind them") { await hasButtonsOnTop() })
    func whatGoesUpEndsBelowTheBar() async throws {
        let (app, player, client) = try await playing()
        let (window, host) = try window(NowPlayingView(player: player, client: client).environment(app).dynamicTypeSize(.accessibility5), size: CGSize(width: 390, height: 600))
        host.traitOverrides.horizontalSizeClass = .compact
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(500))
        try await expect(window, says: ["Three Parts"])
        func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
        let page = try #require(views(host.view).compactMap { $0 as? UIScrollView }.max { $0.contentSize.height < $1.contentSize.height })
        let bar = try #require(views(host.view).compactMap { $0 as? UINavigationBar }.first)
        let title = try #require(try Screen.lines(of: window).first { $0.text.contains("Three Parts") }).place
        // Counted from below, as Vision does.
        let edge = bar.convert(bar.bounds, to: window).maxY
        page.setContentOffset(CGPoint(x: 0, y: page.contentOffset.y + (window.bounds.height - title.minY) - edge + 4), animated: false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(try !Screen(window).says("Three Parts"))
        await player.stop()
    }

    /// The end of a book closes the list, and the listener did not.
    @Test func theEndOfTheBookForgetsNothing() async throws {
        defaults.set("chapters", forKey: KeptList.key)
        let (app, player, client) = try await playing()
        let (window, _) = try window(NowPlayingView(player: player, client: client).environment(app), size: Self.wide)
        defer { window.isHidden = true }
        try await expect(window, says: ["Lantern"])
        player.seek(to: 35_990)
        await player.handle(.trackEnded(0))
        #expect(player.finished != nil)
        try await expect(window, says: ["Listen Again"], not: ["Lantern"])
        #expect(kept == "chapters")
    }
}
