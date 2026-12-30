import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// From the player or a book to its series, and back.
@MainActor
struct WayToTheSeriesTests {
    private let defaults = UserDefaults(suiteName: "unfold-series-\(UUID().uuidString)")!
    private let north = LibraryStop.shelf(Shelf.id(.series, "North"))
    private var id: Shelf.ID { Shelf.id(.series, "North") }

    @Test func thePlayerFoldsDownAndTheLibraryShowsTheSeries() {
        let navigation = Navigation(defaults: defaults)
        navigation.tab = .stats
        navigation.statsPath = [.book("n1")]
        navigation.show("n1", isLoaded: true, isWide: false)
        navigation.openSeries(id)
        #expect(navigation.nowPlaying == nil && navigation.tab == .library && navigation.libraryPath == [north])
        // Stats is as it was.
        #expect(navigation.statsPath == [.book("n1")])
    }

    @Test func aBookOpenedFromStatsKeepsItsSeriesPagesThere() {
        let navigation = Navigation(defaults: defaults)
        navigation.statsPath = [.book("n1"), north]
        let strip = navigation.strip(of: id)
        navigation.libraryPath = [.downloads]
        #expect(navigation.strip(of: id) === strip)
        navigation.statsPath = []
        #expect(navigation.strip(of: id) !== strip)
    }

    @Test func aBooksPageOverTheTabsGoesTooAndNoPlayerFollows() {
        let navigation = Navigation(defaults: defaults)
        navigation.show("n1", isLoaded: false, isWide: false)
        navigation.openSeries(id)
        navigation.bookPageClosed(isWide: false)
        #expect(navigation.bookPage == nil && navigation.nowPlaying == nil && navigation.libraryPath == [north])
    }

    @Test func thePlayerBesideThePagesStays() {
        let navigation = Navigation(defaults: defaults)
        navigation.isPlayerBeside = true
        navigation.openSeries(id)
        #expect(navigation.isPlayerBeside && navigation.libraryPath == [north])
    }

    /// Back leads to what was open in the Library, and never twice to the same series.
    @Test func theSeriesStandsOnWhatWasOpen() {
        let navigation = Navigation(defaults: defaults)
        navigation.libraryPath = [.downloads]
        navigation.openSeries(id)
        #expect(navigation.libraryPath == [.downloads, north])
        navigation.libraryPath.append(.book("n2"))
        navigation.openSeries(id)
        #expect(navigation.libraryPath == [.downloads, north])
    }

    /// Folding a Duo makes the page anew. Opened again later, it begins at the next book.
    @Test func theOpenCoverIsKeptAsLongAsThePageIsOpen() {
        let navigation = Navigation(defaults: defaults)
        navigation.libraryPath = [north]
        navigation.strip(of: id).go(to: 3, glides: false)
        navigation.libraryPath.append(.book("n2"))
        navigation.statsPath = [.downloads]
        #expect(navigation.strip(of: id).open == 3)
        navigation.libraryPath = []
        navigation.libraryPath = [north]
        #expect(navigation.strip(of: id).open == nil)
    }

    @Test func aListPutAwayStaysAway() {
        let navigation = Navigation(defaults: defaults)
        #expect(!navigation.isListHidden)
        navigation.isListHidden = true
        for page in [.books] + navigation.lists.shown {
            navigation.libraryPage = page
            #expect(navigation.isListHidden)
        }
        #expect(Navigation(defaults: defaults).isListHidden)
    }

    /// The list put away to look at covers leaves the rows of the settings where they are.
    @Test func theRowsOfSettingsArePutAwayOnTheirOwn() {
        let navigation = Navigation(defaults: defaults)
        navigation.isListHidden = true
        #expect(!navigation.areSettingsRowsHidden && !Navigation(defaults: defaults).areSettingsRowsHidden)
        navigation.areSettingsRowsHidden = true
        navigation.isListHidden = false
        #expect(Navigation(defaults: defaults).areSettingsRowsHidden && !Navigation(defaults: defaults).isListHidden)
    }
}

/// The series on the screens, in a window of the test's own.
@MainActor
@Suite(.serialized)
struct SeriesAppTests {
    private struct Shown {
        let app: AppModel
        let library: LibraryModel
        let engine: SilentEngine
        let navigation: Navigation
        let window: UIWindow
    }

    private func open() async throws -> (AppModel, SilentEngine) {
        final class Made { var engine: SilentEngine? }
        let made = Made()
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: SeriesServer(), downloadStore: store) {
            let engine = SilentEngine()
            made.engine = engine
            return engine
        }
        await app.start()
        await app.library?.load()
        await app.browse?.settled()
        return (app, try #require(made.engine))
    }

    private func window(_ page: some View) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: page)
        window.makeKeyAndVisible()
        return window
    }

    private func show() async throws -> Shown {
        let (app, engine) = try await open()
        let player = try #require(app.player), library = try #require(app.library), client = try #require(app.client)
        library.filter = .all
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-series-\(UUID().uuidString)")!)
        navigation.tab = .library
        let window = try window(MainView(library: library, player: player, client: client, tappedBook: .constant(nil), navigation: navigation)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        try await Task.sleep(for: .seconds(1))
        return Shown(app: app, library: library, engine: engine, navigation: navigation, window: window)
    }

    private let north = LibraryStop.shelf(Shelf.id(.series, "North"))

    @Test func thePlayerNamesTheSeriesOfABookThatIsInOne() async throws {
        let (app, _) = try await open()
        let player = try #require(app.player), client = try #require(app.client)
        for (book, isInOne) in [("n1", true), ("alone", false)] {
            await player.play(book)
            let window = try window(NowPlayingView(player: player, client: client).environment(app).environment(\.openSeries) { _ in })
            defer { window.isHidden = true }
            try await expect(window, says: isInOne ? ["Book n1", "North"] : ["Book alone"], not: isInOne ? [] : ["North"])
        }
        await player.stop()
    }

    @Test func thePageIsOfTheWholeSeriesAndFollowsThePlace() async throws {
        let shown = try await show()
        defer { shown.window.isHidden = true }
        shown.navigation.libraryPath = [north]
        let shelf = try #require(shown.app.browse?.shelf(Shelf.id(.series, "North")))
        func times() -> [Double] {
            let sum = shelf.figures(in: shown.library.progress)
            return [Double(sum.finished), sum.listened, sum.left]
        }
        #expect(times() == [0, 5000, 139_000])
        try await expect(shown.window, says: ["Ben Example · 4 books · 40 h", "1 h 23 min listened", "38 h 37 min left",
                                              "Carry On: Book n1 · 8 h 37 min left", "Books", "Download the Rest (4)"])
        shown.library.note(MediaProgress(libraryItemId: "n1", currentTime: 36_000, duration: 36_000, isFinished: true))
        #expect(times() == [1, 36_000, 108_000])
        try await expect(shown.window, says: ["4 books, 1 finished", "10 h 0 min listened", "30 h 0 min left", "Next: Book n2 · 10 h 0 min", "Download the Rest (3)"],
                         not: ["Book n1 · 8 h"])
        // Finished books are not worth the room: with nothing left to hear there is nothing to download.
        for id in ["n2", "n3", "n4"] { shown.library.note(MediaProgress(libraryItemId: id, currentTime: 0, duration: 36_000, isFinished: true)) }
        #expect(times() == [4, 144_000, 0])
        try await expect(shown.window, says: ["4 books, all finished", "0 min left", "Listen Again: Book n1"], not: ["Download the Rest"])
    }

    /// The strip and the line under it look at another book; the button stays with the one it plays.
    @Test func theLineNamesTheOpenBookAndTheButtonStays() async throws {
        let shown = try await show()
        defer { shown.window.isHidden = true }
        shown.navigation.libraryPath = [north]
        func hand(in view: UIView) -> (AlongTheLine.Hand, UIView)? {
            for finger in view.gestureRecognizers ?? [] { if let hand = finger.delegate as? AlongTheLine.Hand { return (hand, view) } }
            for part in view.subviews { if let found = hand(in: part) { return found } }
            return nil
        }
        #expect(try await becomes { (hand(in: shown.window)?.1.bounds.width ?? 0) > 0 })
        let (finger, line) = try #require(hand(in: shown.window))
        #expect(line.bounds.height == 44)
        finger.line?.ended(line.bounds.width * 0.6)
        try await expect(shown.window, says: ["Book 3 · Book n3", "Carry On: Book n1 · 8 h 37 min left"], not: ["listened"])
        // Heard before book 1, which stays the next one.
        shown.library.note(MediaProgress(libraryItemId: "n3", currentTime: 0, duration: 36_000, isFinished: true, lastUpdate: -1))
        try await expect(shown.window, says: ["Book 3 · Book n3", "Finished"])
        finger.line?.ended(1)
        try await expect(shown.window, says: ["11 h 23 min listened", "28 h 37 min left"], not: ["Book 3 · Book n3"])
    }

    @Test func theLineSaysThatItsBookPlays() async throws {
        let shown = try await show()
        defer { shown.window.isHidden = true }
        shown.navigation.libraryPath = [north]
        let player = try #require(shown.app.player)
        try await expect(shown.window, says: ["Carry On: Book n1"])
        await player.play("n1")
        try await expect(shown.window, says: ["Now Playing: Book n1"], not: ["Carry On: Book n1"])
        await player.pause()
        try await expect(shown.window, says: ["Carry On: Book n1"], not: ["Now Playing"])
        await player.stop()
    }

    /// As in `TabsTests`: a book that plays draws neither the tabs nor the page again.
    @Test func aSeriesOnTheScreenDoesNotFollowEachSecond() async throws {
        let shown = try await show()
        defer { shown.window.isHidden = true }
        shown.navigation.libraryPath = [north]
        let player = try #require(shown.app.player)
        await player.play("n1")
        try await Task.sleep(for: .seconds(1))
        let before = Redraws.counts
        for second in 1...30 {
            shown.engine.reach(5000 + Double(second))
            await player.tick()
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(Array(Redraws.counts.filter { $0.value != before[$0.key] }.keys) == ["CurrentBookBar"])
        await player.stop()
    }

    /// The list first, then what was chosen. A page with no title and no button has no bar.
    private func stacks(_ shown: Shown) -> [UINavigationController] {
        func all(in parent: UIViewController?) -> [UINavigationController] {
            (parent?.children ?? []).flatMap { (($0 as? UINavigationController).map { [$0] } ?? []) + all(in: $0) }
        }
        return all(in: shown.window.rootViewController).filter { $0.view.window != nil }.sorted { place($0).minX < place($1).minX }
    }

    private func place(_ stack: UINavigationController) -> CGRect { stack.view.convert(stack.view.bounds, to: nil) }

    private func halves(_ shown: Shown) -> [CGRect] { stacks(shown).map(place) }

    /// What the bar of each half has of the list's button and Back, by their names for VoiceOver.
    private func buttons(_ shown: Shown) -> [[String]] {
        stacks(shown).map { $0.navigationBar.buttonNames.filter(["Hide List", "Show List", "Back"].contains) }
    }

    private func turn(_ shown: Shown, _ size: UIUserInterfaceSizeClass) async throws {
        shown.window.traitOverrides.horizontalSizeClass = size
        try await Task.sleep(for: .seconds(1))
    }

    @Test func theListGoesAwayAndThePageTakesItsRoom() async throws {
        let shown = try await show()
        defer { shown.window.isHidden = true }
        shown.navigation.libraryPath = [north]
        try await turn(shown, .regular)
        let open = halves(shown), width = shown.window.bounds.width
        try #require(open.count == 2)
        #expect(open[0].minX >= 0 && open[1].minX > 0)
        #expect(buttons(shown) == [[], ["Hide List", "Back"]])
        let player = try #require(shown.app.player)
        await player.play("n1")
        shown.navigation.isListHidden = true
        // With a book just started the way there can take longer than a second.
        #expect(try await becomes { halves(shown).last?.minX == 0 })
        let away = halves(shown)
        try #require(away.count == 2)
        // It keeps its size, off to the side, and so its place.
        #expect(away[0].maxX <= width - away[1].width + 1 && abs(away[0].width - open[0].width) < 1)
        #expect(away[1].width > open[1].width + open[0].width - 2)
        #expect(buttons(shown) == [[], ["Show List", "Back"]])
        // Folded there are no halves, and opened again the list is still away.
        try await turn(shown, .compact)
        #expect(halves(shown).count == 1 && halves(shown)[0].minX >= 0 && shown.navigation.libraryPath == [north])
        #expect(buttons(shown) == [[]])
        try await turn(shown, .regular)
        #expect(halves(shown) == away)
        // A book on top of the series, and with nothing chosen: away all the same, and there is a way back.
        shown.navigation.libraryPath = [north, .book("n2")]
        try await Task.sleep(for: .seconds(1))
        #expect(halves(shown) == away && buttons(shown).last?.contains("Show List") == true)
        shown.navigation.libraryPath = []
        try await Task.sleep(for: .seconds(1))
        #expect(halves(shown) == away && buttons(shown) == [[], ["Show List"]])
        shown.navigation.isListHidden = false
        #expect(try await becomes { halves(shown) == open && buttons(shown) == [[], ["Hide List"]] })
        #expect(player.isPlaying && player.session?.libraryItemId == "n1")
        await player.stop()
    }
}
