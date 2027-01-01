import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// The Library's page with what is being heard on top of it, in a window of the test's own.
@MainActor
@Suite(.serialized)
struct OnePageTests {
    /// Two series of three and a single book, thirty more for the page to scroll, and the places the test gives them.
    final class PageServer: HTTPTransport, @unchecked Sendable {
        private let small = SmallServer()
        private let places: String
        private let begun: [String]
        private let ebooks: [String: [String]]
        /// A book that reaches the library later.
        var isStillToCome: String?
        private static func item(_ id: String, _ title: String, _ series: String = "", added: Int = 0) -> String {
            // "North #2" as the server has it in full.
            let parts = series.components(separatedBy: " #")
            let listed = parts.count < 2 ? "" : #","series":[{"id":"\#(parts[0])","name":"\#(parts[0])","sequence":"\#(parts[1])"}]"#
            return #"{"id":"\#(id)","libraryId":"lib","addedAt":\#(added),"media":{"metadata":{"title":"\#(title)","authorName":"Ada Example","narratorName":"Cy Reader","seriesName":"\#(series)"\#(listed)},"duration":36000}}"#
        }
        private let items = [item("b1", "Three Parts")] + (1...3).flatMap {
            [item("n\($0)", "Northern Line \($0)", "North #\($0)"), item("s\($0)", "Salt Harbor \($0)", "South #\($0)")]
        } + (10...39).map { item("w\($0)", "Winter Book \($0)", "Winter #\($0)", added: $0) }

        /// `begun` are in progress, the first heard last. `ebooks` are what each of the server's two filters finds.
        init(begun: [String], ebooks: [String: [String]] = [:]) {
            self.begun = begun
            self.ebooks = ebooks
            places = begun.enumerated().map { #"{"libraryItemId":"\#($1)","currentTime":5000,"duration":36000,"isFinished":false,"lastUpdate":\#(900 - $0)}"# }.joined(separator: ",")
        }

        func count(_ suffix: String) -> Int { small.count(suffix) }
        func loseSignal(_ lost: Bool = true) { small.loseSignal(lost) }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let answer = try await small.send(request)
            let path = request.url?.path() ?? ""
            func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
            if path.hasPrefix("/api/items/"), let item = items.first(where: { $0.contains(#""id":"\#(request.url!.lastPathComponent)""#) }) { return ok(item) }
            if let filter = request.url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })?.queryItems?.first(where: { $0.name == "filter" })?.value,
               filter.hasPrefix("ebooks."), let kind = Data(base64Encoded: String(filter.dropFirst("ebooks.".count))).map({ String(decoding: $0, as: UTF8.self) }) {
                let books = (ebooks[kind] ?? []).compactMap { id in items.first { $0.contains(#""id":"\#(id)""#) } }
                    .map { kind == "ebook" ? $0.replacing(#""duration""#, with: #""ebookFormat":"epub","duration""#) : $0 }
                return ok(#"{"results":[\#(books.joined(separator: ","))],"total":\#(books.count)}"#)
            }
            if let filter = request.url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })?.queryItems?.first(where: { $0.name == "filter" })?.value,
               let series = Data(base64Encoded: String(filter.dropFirst("series.".count))).map({ String(decoding: $0, as: UTF8.self) }) {
                let books = items.filter { $0.contains(#""series":[{"id":"\#(series)""#) }
                return ok(#"{"results":[\#(books.joined(separator: ","))],"total":\#(books.count)}"#)
            }
            if path.hasSuffix("/items") {
                let items = items.filter { item in isStillToCome.map { !item.contains(#""id":"\#($0)""#) } ?? true }
                return ok(#"{"results":[\#(items.joined(separator: ","))],"total":\#(items.count)}"#)
            }
            if path.hasSuffix("/items-in-progress") {
                let begun = begun.compactMap { id in items.first { $0.contains(#""id":"\#(id)""#) } }
                return ok(#"{"libraryItems":[\#(begun.joined(separator: ","))]}"#)
            }
            if path == "/api/me" { return ok(#"{"mediaProgress":[\#(places)],"bookmarks":[]}"#) }
            if path.hasSuffix("/playlists") { return ok(#"{"results":[]}"#) }
            if path.hasSuffix("/collections") { return ok(#"{"results":[{"id":"c1","name":"Winter Evenings","books":[\#(items[3]),\#(items[6])]}]}"#) }
            return answer
        }
    }

    struct Shown {
        let app: AppModel
        let player: Player
        let library: LibraryModel
        let engine: SilentEngine
        let navigation: Navigation
        let window: UIWindow
    }

    static func show(_ server: PageServer, type: UIContentSizeCategory? = nil, store: DownloadStore? = nil, _ set: (Navigation) -> Void = { _ in }) async throws -> Shown {
        final class Made { var engine: SilentEngine? }
        let made = Made()
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)")
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: store ?? DownloadStore(root: folder)) {
            let engine = SilentEngine()
            made.engine = engine
            return engine
        }
        await app.start()
        let player = try #require(app.player), library = try #require(app.library), client = try #require(app.client)
        library.filter = .all
        library.sort = .title
        await library.load()
        // With no library there is nothing to work it out from.
        if !library.couldNotLoad { await app.discover?.settled() }
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-page-\(UUID().uuidString)")!)
        set(navigation)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.closed()
        if let type { window.traitOverrides.preferredContentSizeCategory = type }
        window.rootViewController = UIHostingController(rootView: MainView(library: library, player: player, client: client, tappedBook: .constant(nil),
                                                                          navigation: navigation)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1))
        return Shown(app: app, player: player, library: library, engine: try #require(made.engine), navigation: navigation, window: window)
    }

    private func all<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + all(type, in: $0) }
    }

    private func books(_ shown: Shown) throws -> UIScrollView {
        try #require(all(UIScrollView.self, in: shown.window).filter { $0.window != nil }.max { $0.contentSize.height < $1.contentSize.height })
    }

    private func dots(_ shown: Shown) -> UIPageControl? { all(UIPageControl.self, in: shown.window).first { $0.window != nil } }

    @Test func theBookInProgressIsThereWithNoTap() async throws {
        let shown = try await Self.show(PageServer(begun: ["n1"]))
        defer { shown.window.isHidden = true }
        #expect(shown.navigation.deck.ids == ["n1"] && shown.navigation.areCardsInView)
        try await expect(shown.window, says: ["Northern Line 1", "North · Book 1", "8 h 37 min left", "Resume", "Up Next"],
                         not: ["Discover", "Northern Line 2"])
        // Alone it has no dots.
        #expect(dots(shown) == nil)
    }

    /// An open Duo upright has the page of a closed one, and turned on its side the player beside the list.
    @Test func anOpenDuoHasTwoHalvesOnlyOnItsSide() async throws {
        let shown = try await Self.show(PageServer(begun: ["n1"]))
        defer { shown.window.isHidden = true }
        let host = try #require(shown.window.rootViewController)
        host.traitOverrides.horizontalSizeClass = .regular
        host.traitOverrides.verticalSizeClass = .regular
        // Near the Duo's sizes and none of them: UIKit gives a window as large as the screen the size of its scene.
        for size in [CGSize(width: 660, height: 940), CGSize(width: 940, height: 660), CGSize(width: 660, height: 940)] {
            shown.window.frame.size = size
            try #require(shown.window.frame.size == size)
            let isUpright = size.width < size.height
            try await expect(shown.window, says: isUpright ? ["Resume", "Series"] : ["Chapters", "AirPlay", "Series"], not: isUpright ? ["AirPlay"] : ["Resume"], "\(size)")
        }
    }

    @Test func resumePlaysAndOpensNothing() async throws {
        let shown = try await Self.show(PageServer(begun: ["b1", "n1"]))
        defer { shown.window.isHidden = true }
        // The second card, whose book then is the latest heard: it stays where the finger is.
        shown.navigation.deck.show("n1")
        await shown.navigation.resume("n1", with: shown.player)
        #expect(shown.player.session?.libraryItemId == "n1" && shown.player.isPlaying)
        try await expect(shown.window, says: ["Pause", "Northern Line 1"], not: ["Resume"])
        #expect(shown.navigation.deck.ids == ["b1", "n1"] && shown.navigation.deck.chosen == "n1")
        #expect(shown.navigation.nowPlaying == nil && shown.navigation.libraryPath.isEmpty && shown.window.rootViewController?.presentedViewController == nil)
        await shown.navigation.resume("n1", with: shown.player)
        #expect(!shown.player.isPlaying)
        await shown.player.stop()
    }

    @Test func theCardsHaveDotsAndNothingBelowMoves() async throws {
        let shown = try await Self.show(PageServer(begun: ["n1", "b1", "s1"]))
        defer { shown.window.isHidden = true }
        #expect(shown.navigation.deck.ids == ["n1", "b1", "s1"])
        #expect(try await becomes { dots(shown)?.numberOfPages == 3 && dots(shown)?.currentPage == 0 })
        let height = try books(shown).contentSize.height
        shown.navigation.deck.show("b1")
        try await expect(shown.window, says: ["Three Parts"], not: ["Next in the series", "Northern Line 2"])
        #expect(dots(shown)?.currentPage == 1)
        #expect(try books(shown).contentSize.height == height)
        shown.navigation.deck.show("s1")
        try await expect(shown.window, says: ["Salt Harbor 1"], not: ["Next in the series", "Salt Harbor 3"])
        #expect(try books(shown).contentSize.height == height)
    }

    @Test func aBookStartedElsewhereIsTheOneShownOnComingBack() async throws {
        let shown = try await Self.show(PageServer(begun: ["b1", "n1", "s1"]))
        defer { shown.window.isHidden = true }
        shown.navigation.tab = .profile
        try await Task.sleep(for: .seconds(1))
        await shown.player.play("s1")
        shown.navigation.tab = .library
        #expect(try await becomes { shown.navigation.deck.chosen == "s1" })
        #expect(shown.navigation.deck.ids.first == "s1")
        await shown.player.stop()
    }

    /// The one added last on top. The page is a list of its own, with the word chosen in the line.
    @Test func newHasTheLatestBooksOnTop() async throws {
        let shown = try await Self.show(PageServer(begun: ["b1"]))
        defer { shown.window.isHidden = true }
        shown.navigation.go(to: .new)
        try await expect(shown.window, says: ["Authors", "New", "Winter Book 39", "Winter Book 38"], not: ["Resume"])
    }

    /// The box has their number, and the page each of them once, with what they have in common with any other list.
    @Test func ebooksAreTheBooksWithSomethingToRead() async throws {
        let shown = try await Self.show(PageServer(begun: [], ebooks: ["ebook": ["s2"] + (30...39).map { "w\($0)" }, "supplementary": ["b1", "s2"]]))
        defer { shown.window.isHidden = true }
        #expect(try await becomes { shown.app.browse?.ebooks?.map(\.id) == ["b1", "s2"] + (30...39).map { "w\($0)" } })
        // Of two digits: the reader passes over one alone at times.
        try await expect(shown.window, says: ["Ebooks", "12"])
        for layout in BookLayout.allCases {
            shown.navigation.layouts[.ebooks] = layout
            shown.navigation.go(to: .ebooks)
            try await expect(shown.window, says: ["Authors", "Ebooks", "Three Parts", "Salt Harbor 2", "Winter Book 30"], not: ["Northern", "Winter Book 10", "All Books"])
            shown.navigation.go(to: .books)
        }
    }

    /// With the main page open, and with the list.
    @Test(arguments: [BookLayouts.Screen.books, .ebooks]) func aNewEbookAppearsByItself(page: BookLayouts.Screen) async throws {
        let server = PageServer(begun: [], ebooks: ["supplementary": ["b1", "w17"]])
        server.isStillToCome = "w17"
        let shown = try await Self.show(server)
        defer { shown.window.isHidden = true }
        shown.navigation.go(to: page)
        #expect(try await becomes { shown.app.browse?.ebooks?.map(\.id) == ["b1"] })
        server.isStillToCome = nil
        await shown.library.load()
        #expect(try await becomes { shown.app.browse?.ebooks?.map(\.id) == ["b1", "w17"] && shown.app.browse?.areEbooksUpToDate == true })
    }

    @Test func aLibraryWithNoEbooksSaysSo() async throws {
        let shown = try await Self.show(PageServer(begun: []))
        defer { shown.window.isHidden = true }
        #expect(try await becomes { shown.app.browse?.ebooks?.isEmpty == true })
        shown.navigation.go(to: .ebooks)
        try await expect(shown.window, says: ["No Ebooks", "PDF or an ebook"], not: ["Three Parts"])
    }

    /// The server looks through its files for them, which nobody waits for who has no such box.
    @Test func withoutTheBoxTheServerIsNotAskedForEbooks() async throws {
        let server = PageServer(begun: [], ebooks: ["ebook": ["w17"]])
        let shown = try await Self.show(server) { $0.lists[.ebooks] = false }
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Series"], not: ["Ebooks"])
        #expect(shown.app.browse?.ebooks == nil)
        shown.navigation.lists[.ebooks] = true
        #expect(try await becomes { shown.app.browse?.ebooks?.map(\.id) == ["w17"] })
    }

    @Test func discoverIsThereOnlyWithNothingInProgress() async throws {
        let shown = try await Self.show(PageServer(begun: []))
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Discover", "Series"], not: ["Resume"])
        shown.library.note(MediaProgress(libraryItemId: "b1", currentTime: 60, duration: 36_000, isFinished: false, lastUpdate: 9))
        try await expect(shown.window, says: ["Three Parts", "Resume"], not: ["Discover"])
        shown.navigation.libraryPath = [.discover]
        try await expect(shown.window, says: ["Discover"], not: ["Resume"])
    }

    /// Scrolled down: the line of lists on top, and the bar back at the bottom. And the other way.
    @Test func theLineComesOnTopAndTheBarAtTheBottom() async throws {
        let shown = try await Self.show(PageServer(begun: ["b1"]))
        defer { shown.window.isHidden = true }
        func bar() -> Bool { !shown.navigation.showsCurrentBook("b1", isWide: false) }
        /// "Authors" in the top of the window, where no box can be. The places are measured from the bottom.
        func line() throws -> Bool { try Screen.lines(of: shown.window).contains { $0.text.contains("Authors") && $0.place.minY > shown.window.bounds.height - 140 } }
        #expect(!bar())
        #expect(try !line())
        let list = try books(shown), top = list.contentOffset
        list.setContentOffset(CGPoint(x: 0, y: 1200), animated: false)
        #expect(try await becomes { bar() })
        try await Task.sleep(for: .seconds(1))
        #expect(try line())
        // It took no room: the list did not move.
        #expect(abs(list.contentOffset.y - 1200) < 1)
        list.setContentOffset(top, animated: false)
        #expect(try await becomes { !bar() })
        try await Task.sleep(for: .seconds(1))
        #expect(try !line())
    }

    /// On a closed Duo its words ran on behind the camera and the status at the right.
    @Test func theLineEndsWhereTheCoversEnd() async throws {
        let shown = try await Self.show(PageServer(begun: ["b1"]))
        defer { shown.window.isHidden = true }
        shown.window.closed()
        let before = BookLayouts.Screen.allCases.map { ($0, shown.navigation.lists[$0]) }
        defer { for (list, isOn) in before where list != .books { shown.navigation.lists[list] = isOn } }
        for (list, _) in before where list != .books { shown.navigation.lists[list] = true }
        shown.navigation.go(to: .series)
        // Such a margin, whatever the simulator is.
        shown.window.rootViewController?.additionalSafeAreaInsets.right = 70
        try await Task.sleep(for: .seconds(1))
        let bounds = shown.window.bounds, inset = shown.window.rootViewController?.view.safeAreaInsets.right ?? 0
        #expect(inset >= 70)
        func line() throws -> [CGRect] { try Screen.lines(of: shown.window).map(\.place).filter { $0.minY > bounds.height - 140 } }
        #expect(try await becomes { (try? line().isEmpty) == false })
        let end = try #require(try line().map(\.maxX).max())
        #expect(end <= bounds.width - inset - 16 + 4, "it ends at \(end) of \(bounds.width), \(inset) of it margin")
    }

    /// A finger that rests where the card goes out of sight.
    @Test func theBarDoesNotFlickerAtTheEdge() async throws {
        let shown = try await Self.show(PageServer(begun: ["b1"]))
        defer { shown.window.isHidden = true }
        let list = try books(shown), top = list.contentOffset.y
        var gone: CGFloat = 0
        while shown.navigation.areCardsInView, gone < 900 {
            gone += 4
            list.setContentOffset(CGPoint(x: 0, y: top + gone), animated: false)
            try await Task.sleep(for: .milliseconds(30))
        }
        try #require(!shown.navigation.areCardsInView)
        for step in 1...20 {
            list.setContentOffset(CGPoint(x: 0, y: top + gone - (step.isMultiple(of: 2) ? 0 : 12)), animated: false)
            try await Task.sleep(for: .milliseconds(30))
            #expect(!shown.navigation.areCardsInView)
        }
    }

    @Test func onlyTheListsThatAreOnHaveABoxAndAWord() async throws {
        let shown = try await Self.show(PageServer(begun: []))
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Series", "Authors", "Ebooks", "New", "Up Next", "Downloads"], not: ["Narrators", "Lists", "Bookmarks"])
        shown.navigation.lists[.series] = false
        // The search names the series as well.
        func hasBox(_ name: String) throws -> Bool { try Screen.lines(of: shown.window).contains { $0.text.hasPrefix(name) } }
        #expect(try await becomes { (try? hasBox("Series")) == false })
        #expect(try hasBox("Authors"))
        shown.navigation.go(to: .authors)
        try await expect(shown.window, says: ["Books", "Authors", "Ada Example"], not: ["Series", "Narrators", "Lists"])
        for list in shown.navigation.lists.shown { shown.navigation.lists[list] = false }
        #expect(shown.navigation.libraryPage == .books)
        try await expect(shown.window, says: ["All Books"], not: ["Authors", "Downloads"])
    }

    /// A filter names the books and offers all of them again, beside the buttons for them. At the largest text these are below.
    @Test(arguments: [nil, UIContentSizeCategory.accessibilityExtraExtraExtraLarge]) func theHeadingOfTheBooksSaysWhichTheyAre(type: UIContentSizeCategory?) async throws {
        let shown = try await Self.show(PageServer(begun: []), type: type)
        defer { shown.window.isHidden = true }
        for list in shown.navigation.lists.shown { shown.navigation.lists[list] = false }
        // Taller than a phone, so that the heading is on it at any size.
        shown.window.frame.size.height = 2400
        try await expect(shown.window, says: ["All Books", "37"], not: ["Show All"])
        shown.library.filter = .notStarted
        try await expect(shown.window, says: [ProgressFilter.notStarted.title, "37", "Show All"], not: ["All Books"])
        shown.library.filter = .all
    }

    @Test func customizeListsHasThemAll() async throws {
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-page-\(UUID().uuidString)")!)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: CustomizeLists(navigation: navigation))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await expect(window, says: ["Customize Lists", "Series", "Authors", "Ebooks", "New", "Narrators", "Lists", "Up Next", "Downloads", "Bookmarks", "Reset Lists"])
        // The switches of a list with handles can still be used.
        let first = try #require(all(UISwitch.self, in: window).min { $0.convert(CGPoint.zero, to: nil).y < $1.convert(CGPoint.zero, to: nil).y })
        #expect(first.isOn && first.isEnabled)
        first.setOn(false, animated: false)
        first.sendActions(for: .valueChanged)
        #expect(try await becomes { !navigation.lists[.series] })
    }

    @Test func theSearchTakesThePlaceOfThePage() async throws {
        let shown = try await Self.show(PageServer(begun: ["b1"]))
        defer { shown.window.isHidden = true }
        shown.navigation.isSearching = true
        try await expect(shown.window, says: ["Cance"], not: ["Resume"])
        shown.app.browse?.query = "salt"
        try await expect(shown.window, says: ["Cance", "Books", "Salt Harbor 1"], not: ["Winter"])
    }

    /// With nothing downloaded there is only the reason to show.
    @Test func withNoServerThePageSaysSo() async throws {
        let server = PageServer(begun: ["b1"])
        server.loseSignal()
        let shown = try await Self.show(server)
        defer { shown.window.isHidden = true }
        #expect(shown.library.books.isEmpty)
        try await expect(shown.window, says: ["Check your connection"], not: ["All Books"])
        // On an open Duo "Choose a Book" was broken inside a word.
        shown.window.open()
        try await expect(shown.window, says: ["Choose a Book", "Check your connection"])
        shown.window.closed()
        server.loseSignal(false)
        await shown.library.load()
        try await expect(shown.window, says: ["Three Parts", "Resume"], not: ["Check your connection"])
    }

    /// Opened with no signal: the book in progress was nowhere, though it was on the device with its place.
    @Test func withNoServerTheDownloadedBookIsThereToGoOnWith() async throws {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let server = PageServer(begun: ["n1", "b1"])
        try await Self.show(server, store: store).window.isHidden = true
        let file = DownloadedBook.File(track: AudioTrack(index: 1, duration: 36_000), name: "track-1.mp3")
        try store.save(DownloadedBook(id: "b1", title: "Three Parts", author: "Ada Example", duration: 36_000, chapters: [], files: [file], downloadedAt: Date()))
        try Data([0]).write(to: store.fileURL(for: "b1", name: file.name))
        server.loseSignal()
        let shown = try await Self.show(server, store: store)
        defer { shown.window.isHidden = true }
        #expect(shown.library.books.isEmpty && shown.library.continueListening.map(\.id) == ["b1"])
        // Only the sync sign says why.
        try await expect(shown.window, says: ["Three Parts", "8 h 37 min left", "Resume", "Offline"], not: ["Northern Line 1", "Check your connection", "Try Again"])
        shown.navigation.libraryPage = .series
        try await expect(shown.window, says: ["Series"], not: ["Check your connection", "Try Again"])
        shown.navigation.libraryPage = .books
        // On another tab the small player has it.
        shown.navigation.tab = .profile
        try await expect(shown.window, says: ["Three Parts", "13% · 8 h 37 min left"])
    }

    /// The player's own controls on the screen: one set of them, or none.
    private func players(_ shown: Shown) -> Int { all(UISlider.self, in: shown.window).filter { $0.window != nil }.count }

    /// In the right half the player, until something is opened there, and again when that is closed.
    @Test func aWidePageHasTheBooksAndThePlayer() async throws {
        let shown = try await Self.show(PageServer(begun: ["n1", "b1"]))
        defer { shown.window.isHidden = true }
        shown.window.open()
        await shown.player.play("n1")
        try await expect(shown.window, says: ["Series", "Also Started", "Three Parts", "Northern Line 1"], not: ["Resume", "Listening"])
        #expect(try await becomes { players(shown) == 1 })
        #expect(shown.navigation.showsCurrentBook("n1", isWide: true))
        shown.navigation.libraryPath = [.book("s1")]
        try await expect(shown.window, says: ["Salt Harbor 1", "Series"])
        #expect(try await becomes { players(shown) == 0 })
        #expect(!shown.navigation.showsCurrentBook("n1", isWide: true))
        // The small bar's tap, and Play on a book's page.
        shown.navigation.show("n1", isLoaded: true, isWide: true)
        #expect(try await becomes { players(shown) == 1 })
        #expect(shown.navigation.nowPlaying == nil && shown.player.isPlaying)
        // The list goes and comes back: the same one player, and the sound goes on.
        for isAway in [true, false] {
            shown.navigation.isListHidden = isAway
            try await Task.sleep(for: .seconds(1))
            #expect(players(shown) == 1 && shown.player.isPlaying && shown.player.session?.libraryItemId == "n1")
        }
        await shown.player.stop()
    }

    /// Looking at the book heard last asks the server for nothing: only Play opens it.
    @Test func aBookThatWaitsInThePlayerIsNotLoaded() async throws {
        let server = PageServer(begun: ["n1", "b1"])
        let shown = try await Self.show(server)
        defer { shown.window.isHidden = true }
        for isAway in [false, true] {
            shown.navigation.isListHidden = isAway
            shown.window.open()
            // An hour and 23 minutes of ten hours. The reader drops the small "1:" at times: what is left says the same.
            try await expect(shown.window, says: ["Northern Line 1", "13% · 8 h 37 min left", "-8:36:40"])
            #expect(players(shown) == 1)
        }
        #expect(shown.player.session == nil && !shown.engine.isPlaying)
        #expect(server.count("/play") == 0)
    }

    @Test func aWidePageWithNothingBegunHasBooksToBegin() async throws {
        let shown = try await Self.show(PageServer(begun: []))
        defer { shown.window.isHidden = true }
        shown.window.open()
        try await expect(shown.window, says: ["Discover", "All Books"], not: ["Also Started"])
        #expect(players(shown) == 0)
    }

    @Test func theLargestTextFits() async throws {
        let shown = try await Self.show(PageServer(begun: ["n1"]), type: .accessibilityExtraExtraExtraLarge)
        defer { shown.window.isHidden = true }
        let list = try books(shown)
        #expect(list.contentSize.width <= list.bounds.width)
        list.setContentOffset(CGPoint(x: 0, y: 300), animated: false)
        try await expect(shown.window, says: ["Resume"])
    }

    /// As in `TabsTests`, with several cards and rows that are worked out from the places.
    @Test func aBookThatPlaysDrawsOnlyItsOwnCard() async throws {
        let shown = try await Self.show(PageServer(begun: ["n1", "b1", "s1"]))
        defer { shown.window.isHidden = true }
        await shown.player.play("n1")
        try await Task.sleep(for: .seconds(1))
        let before = Redraws.counts, turns = shown.library.turns
        for second in 1...45 {
            shown.engine.reach(5000 + Double(second))
            await shown.player.tick()
            if second % 15 == 0 {
                shown.library.note(MediaProgress(libraryItemId: "n1", currentTime: 5000 + Double(second), duration: 36_000, isFinished: false))
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        let redrawn = Redraws.counts.filter { $0.value != before[$0.key] }
        #expect(Set(redrawn.keys) == ["CardTime"], "\(redrawn), before \(before)")
        // Two parts of one card, and not those of the others with it: they hear of a saved place only.
        #expect(Redraws.counts["CardTime", default: 0] - before["CardTime", default: 0] <= 120)
        #expect(shown.library.turns == turns)
        await shown.player.stop()
    }
}
