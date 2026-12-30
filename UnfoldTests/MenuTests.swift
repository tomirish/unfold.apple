import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// One owner of what opens over the tabs: the player and a book's page are never both there.
@MainActor
struct NavigationTests {
    private let navigation = Navigation()

    @Test func thePlayerOpensOverEverythingUnlessItIsBeside() {
        navigation.isPlayerBeside = true
        navigation.openPlayer(isWide: true)
        #expect(navigation.nowPlaying == nil)
        // Folded there is no room beside.
        navigation.openPlayer(isWide: false)
        #expect(navigation.nowPlaying != nil)
    }

    @Test func aBookThatIsLoadedShowsThePlayerAndAnotherItsPage() {
        navigation.show("b1", isLoaded: true, isWide: false)
        #expect(navigation.nowPlaying != nil && navigation.bookPage == nil)
        navigation.closeEverything()
        #expect(navigation.nowPlaying == nil)
        navigation.show("b2", isLoaded: false, isWide: false)
        #expect(navigation.nowPlaying == nil && navigation.bookPage?.id == "b2")
    }

    /// A widget tapped with the player open asked for a second player over the first.
    @Test func whatIsOpenAlreadyStays() {
        navigation.show("b1", isLoaded: true, isWide: false)
        let first = navigation.nowPlaying?.id
        navigation.show("b1", isLoaded: true, isWide: false)
        navigation.show("b2", isLoaded: false, isWide: false)
        #expect(navigation.nowPlaying?.id == first && navigation.bookPage == nil)
    }

    @Test func thePlayerWaitsUntilThePageHasGone() {
        navigation.show("b2", isLoaded: false, isWide: false)
        navigation.openPlayer(isWide: false)
        #expect(navigation.bookPage == nil && navigation.nowPlaying == nil)
        navigation.bookPageClosed(isWide: false)
        #expect(navigation.nowPlaying != nil)
        navigation.closeEverything()
        // Closed by hand, nothing follows.
        navigation.show("b2", isLoaded: false, isWide: false)
        navigation.bookPage = nil
        navigation.bookPageClosed(isWide: false)
        #expect(navigation.nowPlaying == nil)
    }
}

/// The tabs in a window of the test's own.
@MainActor
@Suite(.serialized)
struct TabsTests {
    private final class Link { var book: String? }

    private struct Shown {
        let app: AppModel
        let player: Player
        let library: LibraryModel
        let engine: SilentEngine
        let navigation: Navigation
        let window: UIWindow
        let link: Link
    }

    private func show(_ server: SmallServer = SmallServer()) async throws -> Shown {
        final class Made { var engine: SilentEngine? }
        let made = Made()
        let downloads = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: downloads) {
            let engine = SilentEngine()
            made.engine = engine
            return engine
        }
        await app.start()
        let player = try #require(app.player), library = try #require(app.library), client = try #require(app.client)
        await library.load()
        let navigation = Navigation(), link = Link()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let tapped = Binding(get: { link.book }, set: { link.book = $0 })
        window.rootViewController = UIHostingController(rootView: MainView(library: library, player: player, client: client, tappedBook: tapped,
                                                                          navigation: navigation)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1))
        return Shown(app: app, player: player, library: library, engine: try #require(made.engine), navigation: navigation, window: window, link: link)
    }

    /// Each second of a playing book drew the whole menu again: a slow and warm phone.
    @Test(arguments: [MainTab.library, .stats, .settings])
    func onlyTheSmallBarFollowsABookThatPlays(tab: MainTab) async throws {
        let shown = try await show()
        defer { shown.window.isHidden = true }
        shown.navigation.tab = tab
        await shown.player.play("b1")
        try await Task.sleep(for: .seconds(1))
        let before = Redraws.counts
        for second in 1...60 {
            shown.engine.reach(5000 + Double(second))
            await shown.player.tick()
            // The place is written down every 15 seconds, and the library hears of it.
            if second % 15 == 0 {
                shown.library.note(MediaProgress(libraryItemId: "b1", currentTime: 5000 + Double(second), duration: 36_000, isFinished: false,
                                                 lastUpdate: nil))
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        let redrawn = Redraws.counts.filter { $0.value != before[$0.key] }
        // On the Library's page the book's card says what the bar says elsewhere.
        #expect(Set(redrawn.keys) == (tab == .library ? ["CardTime"] : ["CurrentBookBar"]), "\(tab): \(redrawn), before \(before)")
        let follower = tab == .library ? "CardTime" : "CurrentBookBar"
        #expect(Redraws.counts[follower, default: 0] - before[follower, default: 0] >= 50)
        await shown.player.stop()
    }

    /// Upright, an iPad has its menu at the top, over the inner corner of the player beside the pages.
    @Test(.enabled("only an iPad has its menu there") { await UIDevice.current.userInterfaceIdiom == .pad },
          arguments: [MainTab.library, .stats, .settings])
    func theMenuLiesOnNoButtonOfThePlayerBeside(tab: MainTab) async throws {
        let shown = try await show()
        defer { shown.window.isHidden = true }
        await shown.player.play("b1")
        shown.navigation.isPlayerBeside = true
        shown.navigation.tab = tab
        func subviews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
            view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + subviews(type, in: $0) }
        }
        func tabs(_ controller: UIViewController?) -> UITabBarController? {
            controller as? UITabBarController ?? controller?.children.lazy.compactMap { tabs($0) }.first
        }
        let menu = try #require(tabs(shown.window.rootViewController))
        /// The page has the other half.
        func side() -> UIScrollView? {
            subviews(UIScrollView.self, in: menu.view).first {
                let place = $0.convert($0.bounds, to: menu.view)
                return $0.window != nil && place.height > 400 && place.width < menu.view.bounds.width * 0.6 && place.maxX < menu.view.bounds.width - 100
            }
        }
        #expect(try await becomes { side() != nil })
        try await Task.sleep(for: .seconds(1))
        let top = try #require(side()).adjustedContentInset.top, below = menu.contentLayoutGuide.layoutFrame.minY
        #expect(top >= below && below > 0, "the player begins at \(top), the menu ends at \(below)")
        await shown.player.stop()
    }

    @Test func aPausedBookRedrawsNothing() async throws {
        let shown = try await show()
        defer { shown.window.isHidden = true }
        await shown.player.play("b1")
        await shown.player.pause()
        try await Task.sleep(for: .seconds(1))
        let before = Redraws.counts
        for _ in 1...60 { await shown.player.tick() }
        try await Task.sleep(for: .seconds(3))
        #expect(Redraws.counts == before)
        await shown.player.stop()
    }

    /// The bar's own tap: it used to start a book that wasn't loaded.
    @Test func showingABookNeverStartsTheSound() async throws {
        let shown = try await show()
        defer { shown.window.isHidden = true }
        shown.navigation.show("b1", isLoaded: false, isWide: false)
        try await Task.sleep(for: .seconds(1.5))
        #expect(shown.window.rootViewController?.presentedViewController != nil)
        #expect(shown.player.session == nil && !shown.engine.isPlaying)
        // Play on that page, then the player, one after the other.
        await shown.player.play("b1")
        shown.navigation.openPlayer(isWide: false)
        try await Task.sleep(for: .seconds(2))
        #expect(shown.navigation.bookPage == nil && shown.navigation.nowPlaying != nil)
        #expect(shown.window.rootViewController?.presentedViewController != nil)
        shown.navigation.closeEverything()
        try await Task.sleep(for: .seconds(1))
        await shown.player.stop()
    }
}
