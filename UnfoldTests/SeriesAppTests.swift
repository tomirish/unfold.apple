import SwiftUI
import Testing
import UIKit
import Vision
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
        navigation.homePath = [.book("n1")]
        navigation.show("n1", isLoaded: true, isWide: false)
        navigation.openSeries(id)
        #expect(navigation.nowPlaying == nil && navigation.tab == .library && navigation.libraryPath == [north])
        // Home is as it was.
        #expect(navigation.homePath == [.book("n1")])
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

    @Test func aListPutAwayStaysAway() {
        let navigation = Navigation(defaults: defaults)
        #expect(!navigation.isListHidden)
        navigation.isListHidden = true
        for page in Navigation.libraryPages {
            navigation.libraryPage = page
            #expect(navigation.isListHidden)
        }
        #expect(Navigation(defaults: defaults).isListHidden)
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

    private func words(on window: UIWindow) throws -> String {
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let reading = VNRecognizeTextRequest()
        reading.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: try #require(picture.cgImage)).perform([reading])
        return (reading.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// The reading sometimes loses a space, "1h 23 m", or takes a zero for a letter, "O of 4", or the dot
    /// between two words for a bullet or a full stop. Which dot it is doesn't matter, but there is one.
    private func says(_ text: String, in seen: String) -> Bool {
        func plain(_ words: String) -> String { words.replacing(" ", with: "").replacing("O", with: "0").replacing(/[•.∙⋅・]/, with: "·") }
        return plain(seen).contains(plain(text))
    }

    private func bars(in view: UIView) -> [UINavigationBar] {
        view.subviews.flatMap { (($0 as? UINavigationBar).map { [$0] } ?? []) + bars(in: $0) }
    }

    private let north = LibraryStop.shelf(Shelf.id(.series, "North"))

    @Test func thePlayerNamesTheSeriesOfABookThatIsInOne() async throws {
        let (app, _) = try await open()
        let player = try #require(app.player), client = try #require(app.client)
        for (book, isInOne) in [("n1", true), ("alone", false)] {
            await player.play(book)
            let window = try window(NowPlayingView(player: player, client: client).environment(app).environment(\.openSeries) { _ in })
            defer { window.isHidden = true }
            try await Task.sleep(for: .seconds(1))
            let seen = try words(on: window)
            #expect(seen.contains("Book \(book)"), "\(seen)")
            #expect(seen.contains("North") == isInOne, "\(seen)")
        }
        await player.stop()
    }

    /// Reads the window until it says all of this, for ten seconds at most, and tells what it said last.
    private func reads(_ texts: [String], on window: UIWindow) async throws -> (all: Bool, seen: String) {
        let end = ContinuousClock.now + .seconds(10)
        while true {
            let seen = try words(on: window)
            if texts.allSatisfy({ says($0, in: seen) }) { return (true, seen) }
            if ContinuousClock.now > end { return (false, seen) }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    @Test func thePageIsOfTheWholeSeriesAndFollowsThePlace() async throws {
        let shown = try await show()
        defer { shown.window.isHidden = true }
        shown.navigation.libraryPath = [north]
        var page = try await reads(["Ben Example", "4 books", "40 h", "1 h 23 min listened", "38 h 37 min left", "Carry On", "Book n1 · 8 h 37 min left",
                                    "Books", "Download the Rest (4)"], on: shown.window)
        #expect(page.all, "\(page.seen)")
        shown.library.note(MediaProgress(libraryItemId: "n1", currentTime: 36_000, duration: 36_000, isFinished: true))
        page = try await reads(["4 books, 1 finished", "10 h 0 min listened", "30 h 0 min left", "Book n2 · 10 h 0 min", "Download the Rest (3)"], on: shown.window)
        #expect(page.all, "\(page.seen)")
        // Finished books are not worth the room: with nothing left to hear there is nothing to download.
        for id in ["n2", "n3", "n4"] { shown.library.note(MediaProgress(libraryItemId: id, currentTime: 0, duration: 36_000, isFinished: true)) }
        page = try await reads(["4 books, all finished", "0 min left", "Listen Again"], on: shown.window)
        #expect(page.all && !page.seen.contains("Download"), "\(page.seen)")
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

    /// The place on the screen of the bar of each half: the list first, then what was chosen.
    private func halves(_ shown: Shown) -> [CGRect] {
        bars(in: shown.window).map { $0.convert($0.bounds, to: shown.window) }.sorted { $0.minX < $1.minX }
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
        shown.navigation.isListHidden = true
        try await Task.sleep(for: .seconds(1))
        let away = halves(shown)
        try #require(away.count == 2)
        // It keeps its size, off to the side, and so its place.
        #expect(away[0].maxX <= width - away[1].width + 1 && abs(away[0].width - open[0].width) < 1)
        #expect(away[1].width > open[1].width + open[0].width - 2)
        // Folded there are no halves, and opened again the list is still away.
        try await turn(shown, .compact)
        #expect(halves(shown).count == 1 && halves(shown)[0].minX >= 0 && shown.navigation.libraryPath == [north])
        try await turn(shown, .regular)
        #expect(halves(shown) == away)
        // With nothing chosen the list is there, whatever the setting.
        shown.navigation.libraryPath = []
        try await Task.sleep(for: .seconds(1))
        #expect(halves(shown).first?.minX == open[0].minX && shown.navigation.isListHidden)
        shown.navigation.libraryPath = [north]
        shown.navigation.isListHidden = false
        try await Task.sleep(for: .seconds(1))
        #expect(halves(shown) == open)
    }
}
