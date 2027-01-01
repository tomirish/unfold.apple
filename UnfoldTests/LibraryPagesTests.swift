import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// Where the Library was left.
@MainActor
struct LibraryPlaceTests {
    private let defaults = UserDefaults(suiteName: "unfold-pages-\(UUID().uuidString)")!

    /// The book in progress is above the books, and Unfold opens there.
    @Test func itAlwaysStartsWithTheBooks() {
        let navigation = Navigation(defaults: defaults)
        #expect(navigation.tab == .library && navigation.libraryPage == .books)
        navigation.libraryPage = .narrators
        #expect(Navigation(defaults: defaults).libraryPage == .books)
    }

    @Test func aBoxAndAWordShowTheSameList() {
        let navigation = Navigation(defaults: defaults)
        for list in navigation.lists.shown {
            navigation.isSearching = true
            navigation.go(to: list)
            #expect(navigation.libraryPage == list && !navigation.isSearching)
        }
        navigation.go(to: .books)
        #expect(navigation.libraryPage == .books)
    }

    /// In a wide window the system leaves a list open. Coming from another tab the list is still there.
    @Test func aTapOnTheOpenLibraryGoesToItsMainPage() {
        let navigation = Navigation(defaults: defaults)
        navigation.go(to: .series)
        navigation.tapped(.profile, isWide: true)
        navigation.tapped(.library, isWide: true)
        #expect(navigation.tab == .library && navigation.libraryPage == .series)
        navigation.tapped(.library, isWide: true)
        #expect(navigation.libraryTop == nil)
        navigation.isSearching = true
        navigation.tapped(.library, isWide: true)
        #expect(navigation.libraryTop == nil)
    }

    /// One choice for the boxes and the line, kept on the device. A list put away while it is shown gives way to the books.
    @Test func aHiddenListIsNoPageUntilItIsBack() {
        let navigation = Navigation(defaults: defaults)
        navigation.go(to: .authors)
        navigation.lists[.series] = false
        #expect(navigation.libraryPage == .authors)
        navigation.lists[.authors] = false
        #expect(navigation.libraryPage == .books && navigation.lists.shown == [.ebooks, .new, .upNext, .downloads])
        #expect(Navigation(defaults: defaults).lists == navigation.lists)
        // What leads to it from elsewhere still does.
        navigation.lists[.downloads] = false
        navigation.lists[.upNext] = false
        navigation.libraryPath = [.downloads, .upNext, .shelf(Shelf.id(.author, "Ada Example"))]
        #expect(navigation.libraryPath.count == 3 && navigation.libraryPage == .books)
    }

    /// The Mac's sidebar. What was opened from a list goes with it.
    @Test func aRowOfTheSidebarShowsItsPage() {
        let navigation = Navigation(defaults: defaults)
        #expect(navigation.sidebarRow == .list(.books))
        navigation.libraryPath = [.book("b1")]
        navigation.profilePath = [.stats]
        navigation.sidebarRow = .list(.series)
        #expect(navigation.sidebarRow == .list(.series) && navigation.libraryPath.isEmpty && navigation.profilePath.isEmpty)
        // The Mac lets go of a row with a Command-click: the page stays, and so does its mark.
        navigation.sidebarRow = nil
        #expect(navigation.sidebarRow == .list(.series))
    }

    /// The Mac's field is always there: what is typed lies over any page, and with nothing in it that page is back.
    @Test func typingOpensTheSearchAndAnEmptyFieldEndsIt() {
        let navigation = Navigation(defaults: defaults)
        navigation.sidebarRow = .profile
        navigation.profilePath = [.stats]
        navigation.typed("  ")
        #expect(!navigation.isSearching && navigation.sidebarRow == .profile)
        navigation.typed("no")
        #expect(navigation.isSearching && navigation.sidebarRow == nil && navigation.sidebarPage == .profile)
        // More letters show what they find, over a book opened from the finds.
        navigation.libraryPath = [.book("b1")]
        navigation.typed("nor")
        #expect(navigation.isSearching && navigation.libraryPath.isEmpty)
        navigation.typed("")
        #expect(!navigation.isSearching && navigation.sidebarRow == .profile && navigation.profilePath == [.stats])
    }

    /// The row it came from too, which is not marked meanwhile.
    @Test func anyRowEndsTheSearch() {
        let navigation = Navigation(defaults: defaults)
        navigation.typed("no")
        navigation.libraryPath = [.book("b1")]
        navigation.sidebarRow = .list(.books)
        #expect(!navigation.isSearching && navigation.sidebarRow == .list(.books) && navigation.libraryPath.isEmpty)
    }

    /// From the Mac's player. Profile has no lists, so the series opens over the books; a list stays under it.
    @Test func aSeriesOpensInAPageOfTheLibrary() {
        let navigation = Navigation(defaults: defaults)
        navigation.sidebarRow = .profile
        navigation.openPlayer(isWide: false)
        navigation.openSeries("series Harbor Lights")
        #expect(navigation.nowPlaying == nil && navigation.sidebarRow == .list(.books) && navigation.libraryPath == [.shelf("series Harbor Lights")])
        navigation.sidebarRow = .list(.authors)
        navigation.openSeries("series Harbor Lights")
        #expect(navigation.sidebarRow == .list(.authors) && navigation.libraryPath == [.shelf("series Harbor Lights")])
    }

    /// From the Mac's menu bar, which is there while the player has the window.
    @Test func aRowOfTheSidebarClosesThePlayer() {
        let navigation = Navigation(defaults: defaults)
        navigation.openPlayer(isWide: false)
        navigation.sidebarRow = .list(.series)
        #expect(navigation.nowPlaying == nil && navigation.sidebarRow == .list(.series))
    }

    /// The Mac's sidebar has the books among the lists, with how many there are once they are here.
    @Test func everyListSaysHowManyItHas() async throws {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: OnePageTests.PageServer(begun: []), downloadStore: store) { SilentEngine() }
        await app.start()
        let library = try #require(app.library), browse = try #require(app.browse)
        #expect(BookLayouts.Screen.books.count(in: app) == nil && BookLayouts.Screen.series.count(in: app) == nil)
        await library.load()
        await browse.settled()
        #expect(BookLayouts.Screen.books.count(in: app) == 37 && BookLayouts.Screen.series.count(in: app) == 3)
        #expect(BookLayouts.Screen.lists.count(in: app) == nil && BookLayouts.Screen.bookmarks.count(in: app) == nil)
        await browse.loadLists()
        #expect(BookLayouts.Screen.lists.count(in: app) == 1 && BookLayouts.Screen.downloads.count(in: app) == 0)
    }

    /// The small bar is away only while the card of its own book is on the screen, or on a wide page the player.
    @Test func theBarGivesWayToItsOwnCardAndToThePlayer() {
        let navigation = Navigation(defaults: defaults)
        navigation.deck.open(["b1", "n2"])
        #expect(!navigation.showsCurrentBook("b1", isWide: false) && navigation.showsCurrentBook("b1", isWide: true))
        navigation.areCardsInView = true
        #expect(navigation.showsCurrentBook("b1", isWide: false) && navigation.showsCurrentBook("b1", isWide: true))
        // Another card, a book on top, a list in the place of the books, the search, another tab.
        navigation.deck.show("n2")
        #expect(!navigation.showsCurrentBook("b1", isWide: false))
        navigation.deck.show("b1")
        navigation.libraryPath = [.book("b1")]
        #expect(!navigation.showsCurrentBook("b1", isWide: false) && !navigation.showsCurrentBook("b1", isWide: true))
        navigation.libraryPath = []
        navigation.go(to: .series)
        #expect(!navigation.showsCurrentBook("b1", isWide: false) && navigation.showsCurrentBook("b1", isWide: true))
        navigation.go(to: .books)
        navigation.isSearching = true
        #expect(!navigation.showsCurrentBook("b1", isWide: false) && navigation.showsCurrentBook("b1", isWide: true))
        navigation.isSearching = false
        // With the list away the player has all the room, and is there all the same.
        navigation.isListHidden = true
        #expect(navigation.showsCurrentBook("b1", isWide: true))
        // Under the player over everything the bar stays, until that one is gone.
        navigation.nowPlaying = NowPlayingRequest()
        navigation.nowPlaying = nil
        #expect(!navigation.showsCurrentBook("b1", isWide: false) && !navigation.showsCurrentBook("b1", isWide: true))
        navigation.playerClosed(isWide: true)
        #expect(navigation.showsCurrentBook("b1", isWide: false) && navigation.showsCurrentBook("b1", isWide: true))
        navigation.tab = .profile
        #expect(!navigation.showsCurrentBook("b1", isWide: false) && !navigation.showsCurrentBook("b1", isWide: true))
    }

    @Test func eachPageKeepsItsOwnPlace() {
        let places = ScrollPlaces()
        let books = places.binding(.books, first: "a"), series = places.binding(.series, first: "s")
        books.wrappedValue = "m"
        #expect(books.wrappedValue == "m" && series.wrappedValue == nil)
        // At the top the chips above the first book are to be seen too.
        books.wrappedValue = "a"
        #expect(books.wrappedValue == nil)
        books.wrappedValue = "m"
        places.forget(.books)
        #expect(books.wrappedValue == nil)
    }
}

/// The pages of a large made-up library, in a window of the test's own.
@MainActor
@Suite(.serialized)
struct LibraryPagesTests {
    /// 3000 books in 500 series, by 700 authors, with a list of two.
    private final class BigServer: HTTPTransport, @unchecked Sendable {
        private let small = SmallServer()
        private let lock = NSLock()
        private var log: [String] = []
        var covers: Int { lock.withLock { Set(log.filter { $0.hasSuffix("/cover") }).count } }
        private let books: [String]
        init(_ count: Int) {
            books = (0..<count).map { n in
                #"{"id":"n\#(n)","media":{"metadata":{"title":"The \#(n) Lantern Makers","authorName":"Author \#(n % 700)","narratorName":"Reader \#(n % 90)","seriesName":"Series \#(n % 500) #\#(n / 500 + 1)"},"duration":36000,"coverPath":"x"}}"#
            }
        }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let path = request.url?.path() ?? ""
            lock.withLock { log.append(path) }
            func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
            if path.hasSuffix("/items") {
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
                func number(_ name: String) -> Int { query.first { $0.name == name }?.value.flatMap(Int.init) ?? 0 }
                let from = min(books.count, number("page") * number("limit"))
                return ok(#"{"results":[\#(books[from..<min(books.count, from + number("limit"))].joined(separator: ","))],"total":\#(books.count)}"#)
            }
            if path.hasSuffix("/playlists") {
                return ok(#"{"results":[{"id":"l","name":"Winter","items":[{"libraryItemId":"n4","libraryItem":\#(books[4])},{"libraryItemId":"n9","libraryItem":\#(books[9])}]}]}"#)
            }
            if path.hasSuffix("/collections") { return ok(#"{"results":[]}"#) }
            return try await small.send(request)
        }
    }

    private struct Shown {
        let app: AppModel
        let navigation: Navigation
        let window: UIWindow
    }

    private func show(_ server: BigServer) async throws -> Shown {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)")
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: DownloadStore(root: folder)) { SilentEngine() }
        CoverStore.shared.empty()
        await app.start()
        let player = try #require(app.player), library = try #require(app.library), client = try #require(app.client)
        library.filter = .all
        library.sort = .title
        await library.load()
        await app.browse?.settled()
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-pages-\(UUID().uuidString)")!)
        navigation.tab = .library
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: MainView(library: library, player: player, client: client, tappedBook: .constant(nil),
                                                                          navigation: navigation)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(2))
        return Shown(app: app, navigation: navigation, window: window)
    }

    /// The largest number of milliseconds the screen's own thread was kept by one thing.
    private func longestWait(_ work: () async throws -> Void) async throws -> Double {
        final class Beats { var longest = 0.0, last = ContinuousClock.now, isOver = false }
        let beats = Beats()
        let heart = Task { @MainActor in
            while !beats.isOver {
                try? await Task.sleep(for: .milliseconds(5))
                let now = ContinuousClock.now
                beats.longest = max(beats.longest, Double((now - beats.last).components.attoseconds) / 1e15 + Double((now - beats.last).components.seconds) * 1000)
                beats.last = now
            }
        }
        try await work()
        beats.isOver = true
        await heart.value
        return beats.longest
    }

    @Test(arguments: [600, 3000]) func everyPageOpensAtOnce(count: Int) async throws {
        let server = BigServer(count)
        let shown = try await show(server)
        defer { shown.window.isHidden = true }
        for page in [.books] + shown.navigation.lists.shown {
            for layout in BookLayout.allCases {
                let longest = try await longestWait {
                    shown.navigation.layouts[page] = layout
                    shown.navigation.libraryPage = page
                    try await Task.sleep(for: .milliseconds(700))
                }
                // Half a second is a hang. This is a debug build on a Mac that does other things too.
                #expect(longest < 500, "\(page) as \(layout): \(longest) ms")
            }
        }
        // Only what was on the screen was asked for.
        #expect(server.covers < 200, "\(server.covers)")
    }

    @Test func playOnARowStartsTheBookAndLeavesTheList() async throws {
        let shown = try await show(BigServer(20))
        defer { shown.window.isHidden = true }
        await shown.app.play("n4", from: ["n4", "n9"])
        #expect(shown.app.player?.session?.libraryItemId == "n4" && shown.app.player?.isPlaying == true)
        #expect(shown.navigation.nowPlaying == nil && shown.navigation.libraryPath.isEmpty && shown.navigation.tab == .library)
        await shown.app.player?.stop()
    }

    @Test func theDownloadsOpenFromTheLibrary() async throws {
        let shown = try await show(BigServer(20))
        defer { shown.window.isHidden = true }
        shown.navigation.libraryPath = [.downloads]
        try await Task.sleep(for: .seconds(1))
        #expect(shown.navigation.libraryPath == [.downloads])
        let bars = subviews(UINavigationBar.self, in: shown.window)
        #expect(bars.contains { $0.topItem?.title == "Downloads" })
    }

    /// A list had no way back but the word Books in its line. From any of them, and the search, Back goes to the main page.
    @Test(arguments: [false, true]) func aListHasABackButtonToTheMainPage(isWide: Bool) async throws {
        let shown = try await show(BigServer(20))
        defer { shown.window.isHidden = true }
        if isWide { shown.window.open() } else { shown.window.closed() }
        func stack() -> UINavigationController? {
            func all(_ controller: UIViewController) -> [UIViewController] { [controller] + controller.children.flatMap(all) }
            return shown.window.rootViewController.map(all)?.compactMap { $0 as? UINavigationController }.first { $0.viewIfLoaded?.window != nil }
        }
        #expect(stack()?.viewControllers.count == 1)
        for go in [{ $0.go(to: .series) }, { $0.isSearching = true }] as [(Navigation) -> Void] {
            go(shown.navigation)
            #expect(try await becomes { stack()?.viewControllers.count == 2 })
            // Another list is no further away.
            if !shown.navigation.isSearching { shown.navigation.go(to: .authors) }
            try await Task.sleep(for: .seconds(1))
            let stack = try #require(stack())
            #expect(stack.viewControllers.count == 2 && !stack.isNavigationBarHidden && stack.topViewController?.navigationItem.hidesBackButton == false)
            stack.popViewController(animated: true)
            #expect(try await becomes { shown.navigation.libraryTop == nil })
            #expect(shown.navigation.libraryPage == .books && !shown.navigation.isSearching)
            try await expect(shown.window, says: ["All Books"])
        }
        // A book opened from a list goes back to the list.
        guard !isWide else { return }
        shown.navigation.go(to: .series)
        shown.navigation.libraryPath = [.book("n1")]
        #expect(try await becomes { stack()?.viewControllers.count == 3 })
        try await Task.sleep(for: .seconds(1))
        stack()?.popViewController(animated: true)
        #expect(try await becomes { shown.navigation.libraryPath.isEmpty })
        #expect(shown.navigation.libraryPage == .series)
    }

    /// With nothing typed yet the words below the field stood in a column as wide as a letter.
    @Test(arguments: [false, true]) func theSearchSaysWhatItFindsBeforeAnythingIsTyped(isWide: Bool) async throws {
        let shown = try await show(BigServer(20))
        defer { shown.window.isHidden = true }
        if isWide { shown.window.open() } else { shown.window.closed() }
        shown.navigation.isSearching = true
        try await expect(shown.window, says: ["Search Your Library", "Find books, series"])
    }

    /// The keyboard stood over the page of a book found by the search, above all after a sheet of that page had closed.
    @Test(arguments: [false, true]) func aBookFromTheSearchHasNoKeyboardOverIt(isWide: Bool) async throws {
        let shown = try await show(BigServer(20))
        defer { shown.window.isHidden = true }
        if isWide { shown.window.open() } else { shown.window.closed() }
        func isTyping() -> Bool { subviews(UITextField.self, in: shown.window).contains { $0.isFirstResponder } }
        shown.navigation.isSearching = true
        #expect(try await becomes { isTyping() })
        shown.app.browse?.query = "n"
        try await Task.sleep(for: .seconds(1))
        shown.navigation.libraryPath = [.book("n1")]
        #expect(try await becomes { !isTyping() }, "the keyboard stays")
        try await Task.sleep(for: .seconds(1))
        let root = try #require(shown.window.rootViewController)
        let sheet = UIActivityViewController(activityItems: ["A book"], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = root.view
        root.present(sheet, animated: false)
        try await Task.sleep(for: .seconds(1))
        sheet.dismiss(animated: false)
        try await Task.sleep(for: .seconds(1))
        #expect(!isTyping(), "the keyboard came back after the sheet")
    }

    private func subviews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + subviews(type, in: $0) }
    }

    @Test func theListComesBackWhereItWas() async throws {
        let shown = try await show(BigServer(600))
        defer { shown.window.isHidden = true }
        shown.window.traitOverrides.horizontalSizeClass = .regular
        try await Task.sleep(for: .seconds(1))
        // The books, not the line above them.
        let list = try #require(subviews(UIScrollView.self, in: shown.window).first { $0.contentSize.height > 5000 })
        list.setContentOffset(CGPoint(x: 0, y: 1234), animated: false)
        try await Task.sleep(for: .seconds(1))
        let place = list.contentOffset
        #expect(place.y > 1000)
        for isAway in [true, false, true, false] {
            shown.navigation.isListHidden = isAway
            try await Task.sleep(for: .seconds(1))
            #expect(list.window != nil && list.contentOffset == place)
        }
    }

    /// Folded and opened again: a series and the book on it are still there.
    @Test func whatIsOpenStaysWhenTheWidthChanges() async throws {
        let shown = try await show(BigServer(600))
        defer { shown.window.isHidden = true }
        shown.navigation.libraryPath = [.shelf("series Series 7"), .book("n7")]
        try await Task.sleep(for: .seconds(1))
        for size in [UIUserInterfaceSizeClass.regular, .compact, .regular] {
            shown.window.traitOverrides.horizontalSizeClass = size
            try await Task.sleep(for: .seconds(1))
            #expect(shown.navigation.libraryPath == [.shelf("series Series 7"), .book("n7")])
        }
    }
}
