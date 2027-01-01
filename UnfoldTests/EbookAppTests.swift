import Network
import SwiftUI
import Testing
import UIKit
import WebKit
@testable import Unfold
@testable import UnfoldKit

/// Numbered sentences, so that a page tells where it is.
private func sentences(_ name: String, _ count: Int) -> String {
    (1...count).map { "<p>\(name) sentence \($0) goes on for a while, past the gate and down to the water.</p>" }.joined()
}

private let coast = MadeUpEbook(chapters: [
    .init(file: "one.xhtml", title: "The Gate", body: "<h1>The Gate</h1>" + sentences("Gate", 60)),
    .init(file: "two.xhtml", title: "The Water", body: "<h1>The Water</h1>" + sentences("Water", 60) + #"<p id="lamp">Here hangs the lamp, and <a href="three.xhtml#note">a note</a>.</p>"# + sentences("Lamp", 20)),
    .init(file: "three.xhtml", title: "Notes", body: "<h1>Notes</h1>" + sentences("Note", 40) + #"<p id="note">The lamp was borrowed.</p>"#),
], contents: #"<ol><li><a href="one.xhtml">The Gate</a></li><li><a href="two.xhtml">The Water</a><ol><li><a href="two.xhtml#lamp">The Lamp</a></li></ol></li><li><a href="three.xhtml">Notes</a></li></ol>"#)

/// Counts who calls. It never answers.
private final class Listener: @unchecked Sendable {
    private let listener: NWListener, lock = NSLock()
    private var calls = 0
    var count: Int { lock.withLock { calls } }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init() async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] call in
            self?.lock.withLock { self?.calls += 1 }
            call.cancel()
        }
        listener.start(queue: .global())
        let end = ContinuousClock.now + .seconds(5)
        while port == 0, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        try #require(port != 0)
    }

    deinit { listener.cancel() }
}

@MainActor
@Suite(.serialized)
struct EbookAppTests {
    @MainActor private final class World {
        let app: AppModel, library: LibraryModel, player: Player, client: ABSClient, window: UIWindow
        private let file = BookFile(id: "5", name: "Coast.epub", format: .epub, size: 4_000_000)

        init(_ data: Data, settings: EbookSettings) async throws {
            let server = FilesServer(("5", "Coast.epub"))
            server.give(.file(data))
            let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
            app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: store, ebooks: settings) { SilentEngine() }
            await app.start()
            library = try #require(app.library)
            player = try #require(app.player)
            client = try #require(app.client)
            await library.load()
            window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
            fold()
        }

        func show(_ page: some View) {
            window.rootViewController = UIHostingController(rootView: page.environment(app))
            window.makeKeyAndVisible()
        }

        func showEbook() {
            show(BookFileScreen(file: OpenedBookFile(bookID: "b1", title: "Three Parts", file: file, among: [file]), library: library, player: player, client: client, app: app) {})
        }

        /// A closed phone's window but for a few points: UIKit takes the exact size of the screen for the whole scene's.
        func fold() {
            window.frame = CGRect(x: 0, y: 0, width: 460, height: 670)
            window.traitOverrides.horizontalSizeClass = .compact
        }

        var reader: EbookReader? {
            func find(_ view: UIView) -> EbookWebView? { view as? EbookWebView ?? view.subviews.lazy.compactMap { find($0) }.first }
            return find(window)?.reader
        }

        var kept: EbookPlace? { EbookPlaces(store: app.downloadStore).place(of: file, in: "b1") }

        func opened() async throws -> EbookReader {
            showEbook()
            #expect(try await becomes { self.reader?.isReady == true })
            return try #require(reader)
        }
    }

    private func world(_ book: MadeUpEbook = coast, settings: EbookSettings? = nil) async throws -> World { try await world(book.data, settings: settings) }
    private func world(_ data: Data, settings: EbookSettings? = nil) async throws -> World {
        try await World(data, settings: settings ?? EbookSettings(defaults: UserDefaults(suiteName: "unfold-ebook-\(UUID().uuidString)")!))
    }

    private func ask<Answer>(_ reader: EbookReader, _ script: String) async throws -> Answer? {
        try await reader.view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .world(name: "reader")) as? Answer
    }

    /// The spot that is kept is on the screen.
    private func showsItsPlace(_ reader: EbookReader) async throws -> Bool {
        let first: Int? = try await ask(reader, "return reader.letterAt(\(reader.page))"), next: Int? = try await ask(reader, "return reader.letterAt(\(reader.page + reader.perScreen))")
        let isLast = reader.page + reader.perScreen >= reader.pageCount
        return first! <= reader.place.letter && (isLast || reader.place.letter < next!)
    }

    private func turned(_ reader: EbookReader, _ turn: () -> Void) async throws {
        let page = reader.page, place = reader.place
        turn()
        #expect(try await becomes { reader.isReady && (reader.page != page || reader.place.chapter != place.chapter) && reader.place != place })
    }

    // MARK: Pages

    @Test func itOpensAndTurnsIntoTheNextChapterAndBack() async throws {
        let world = try await world()
        defer { world.window.isHidden = true }
        let reader = try await world.opened()
        let count = reader.pageCount
        #expect(count > 4 && reader.perScreen == 1 && reader.line == "Page 1 of \(count) in this chapter" && reader.percent < 10 && !reader.hasPrevious)
        try await expect(world.window, says: ["The Gate", "Gate sentence 1 goes", "Page 1 of \(count) in this chapter", "\(reader.percent)%"], not: ["Water sentence"])
        try await turned(reader) { reader.next() }
        #expect(reader.page == 1 && reader.place.chapter == 0)
        for _ in 2..<count { try await turned(reader) { reader.next() } }
        #expect(reader.page == count - 1)
        try await expect(world.window, says: ["Gate sentence 60", "Page \(count) of \(count)"])
        try await turned(reader) { reader.next() }
        #expect(reader.place == EbookPlace(chapter: 1, letter: 0) && reader.page == 0 && reader.percent > 25)
        try await expect(world.window, says: ["The Water", "Water sentence 1 goes"])
        // Back is its last page, not its first.
        try await turned(reader) { reader.previous() }
        #expect(reader.place.chapter == 0 && reader.page == count - 1)
        try await expect(world.window, says: ["Gate sentence 60"])
        reader.go(to: EbookHit(id: 0, place: EbookPlace(chapter: 2, letter: 1_000_000), length: 1, before: "", words: "", after: ""))
        _ = try await becomes { reader.isReady && reader.percent == 100 && !reader.hasNext }
        #expect(reader.isReady && reader.percent == 100 && !reader.hasNext, "\(reader.line) \(reader.percent) \(reader.place)")
    }

    /// Two pages on an open phone, and the same spot after folding, unfolding and another size of the text.
    @Test func thePlaceIsKeptAcrossTheFoldAndTheSizeOfTheText() async throws {
        let world = try await world()
        defer { world.window.isHidden = true }
        let reader = try await world.opened()
        for _ in 1...3 { try await turned(reader) { reader.next() } }
        let place = reader.place, page = reader.page
        world.window.open()
        #expect(try await becomes { reader.perScreen == 2 })
        #expect(reader.place == place && reader.page % 2 == 0)
        #expect(try await showsItsPlace(reader))
        #expect(reader.line == "Pages \(reader.page + 1) and \(reader.page + 2) of \(reader.pageCount) in this chapter")
        world.fold()
        #expect(try await becomes { reader.perScreen == 1 && reader.page == page })
        #expect(reader.place == place)
        let settings = world.app.ebooks
        for (size, font) in [(8, EbookSettings.Font.sans), (0, .own), (3, .serif)] {
            let count = reader.pageCount
            settings.size = size
            settings.font = font
            #expect(try await becomes { reader.pageCount != count })
            try await Task.sleep(for: .milliseconds(300))
            #expect(reader.place == place)
            #expect(try await showsItsPlace(reader))
        }
        #expect(reader.page == page)
    }

    /// An odd number of pages has an empty one beside its last.
    @Test func theLastOfAnOddNumberOfPagesIsReached() async throws {
        let world = try await world(MadeUpEbook(chapters: [.init(file: "a.xhtml", title: "A", body: "<p>Alone.</p>")]))
        defer { world.window.isHidden = true }
        world.window.open()
        let alone = try await world.opened()
        #expect(alone.pageCount == 1 && alone.line == "Page 1 of 1 in this chapter" && alone.percent == 100 && !alone.hasNext)
        for count in 10...16 {
            let other = try await self.world(MadeUpEbook(chapters: [.init(file: "a.xhtml", title: "A", body: sentences("S", count * 4))]))
            other.window.open()
            let reader = try await other.opened()
            while reader.hasNext { try await turned(reader) { reader.next() } }
            try await Task.sleep(for: .milliseconds(500))
            let x = reader.view.scrollView.contentOffset.x
            #expect(x == CGFloat(reader.page / 2) * reader.view.bounds.width, "\(reader.pageCount) pages")
            other.window.isHidden = true
        }
    }

    @Test func itOpensWhereItWasLeftWithTheTextAsItWas() async throws {
        let defaults = UserDefaults(suiteName: "unfold-ebook-\(UUID().uuidString)")!
        let world = try await world(settings: EbookSettings(defaults: defaults))
        defer { world.window.isHidden = true }
        world.app.ebooks.size = 5
        let reader = try await world.opened()
        reader.go(to: reader.book.contents[2])
        #expect(try await becomes { reader.isReady && reader.place.chapter == 1 && reader.place.letter > 1_000 })
        #expect(reader.entry?.title == "The Lamp")
        try await turned(reader) { reader.next() }
        #expect(reader.entry?.title == "The Lamp")
        let place = reader.place
        #expect(world.kept == place)
        world.show(Color.clear)
        #expect(try await becomes { world.reader == nil })
        let again = try await world.opened()
        #expect(again.place == place && again !== reader && EbookSettings(defaults: defaults).size == 5)
        #expect(try await showsItsPlace(again))
        await world.app.signOut()
        #expect(world.kept == nil)
    }

    @Test func aTapNearAnEdgeTurnsUnlessItIsOnALink() async throws {
        let linked = MadeUpEbook(chapters: [.init(file: "a.xhtml", title: "A", body: ##"<p><a href="#x" style="display:block;height:200px">A long link</a></p>"## + sentences("A", 80))])
        let world = try await world(linked)
        defer { world.window.isHidden = true }
        let reader = try await world.opened(), width = reader.view.bounds.width
        for x in [0.5, 0.9] {
            reader.tapped(at: CGPoint(x: width * x, y: x == 0.9 ? 60 : 400))
            try await Task.sleep(for: .milliseconds(400))
            #expect(reader.page == 0, "\(x)")
        }
        try await turned(reader) { reader.tapped(at: CGPoint(x: width * 0.9, y: 400)) }
        #expect(reader.page == 1)
        try await turned(reader) { reader.tapped(at: CGPoint(x: width * 0.1, y: 400)) }
        #expect(reader.page == 0)
    }

    /// As the finger leaves it. Beyond the last page the next chapter comes.
    @Test func aSwipeGoesOnIntoTheNextChapter() async throws {
        let world = try await world()
        defer { world.window.isHidden = true }
        let reader = try await world.opened(), scroll = reader.view.scrollView, width = scroll.bounds.width
        #expect(scroll.isPagingEnabled && scroll.contentSize.width == CGFloat(reader.pageCount) * width && scroll.contentSize.height <= scroll.bounds.height)
        func lift(at x: CGFloat, to target: CGFloat, speed: CGFloat) {
            scroll.contentOffset.x = x
            var target = CGPoint(x: target, y: 0)
            reader.scrollViewWillEndDragging(scroll, withVelocity: CGPoint(x: speed, y: 0), targetContentOffset: &target)
        }
        try await turned(reader) { lift(at: width * 0.6, to: width, speed: 1) }
        #expect(reader.page == 1)
        let last = scroll.contentSize.width - width
        try await turned(reader) { lift(at: last, to: last, speed: 1) }
        #expect(reader.page == reader.pageCount - 1 && reader.place.chapter == 0)
        try await turned(reader) { lift(at: last + 70, to: last, speed: 0) }
        #expect(reader.place.chapter == 1 && reader.page == 0)
        try await turned(reader) { lift(at: -20, to: 0, speed: -1) }
        #expect(reader.place.chapter == 0 && reader.page == reader.pageCount - 1)
    }

    /// A novel in one chapter.
    @Test func aBigChapterIsQuick() async throws {
        let world = try await world(MadeUpEbook(chapters: [.init(file: "a.xhtml", title: "A", body: sentences("Big", 15_000))]))
        defer { world.window.isHidden = true }
        let clock = ContinuousClock()
        var reader: EbookReader?
        let opening = try await clock.measure { reader = try await world.opened() }
        let big = try #require(reader)
        #expect(big.pageCount > 1_000)
        let turning = try await clock.measure { for _ in 1...10 { try await turned(big) { big.next() } } }
        let count = big.pageCount
        let sizing = try await clock.measure {
            world.app.ebooks.size = 5
            _ = try await becomes { big.pageCount != count }
        }
        #expect(big.pageCount != count)
        print("big chapter: opened in \(opening), ten turns in \(turning), another size in \(sizing)")
        #expect(opening < .seconds(8) && turning < .seconds(4) && sizing < .seconds(6))
    }

    // MARK: Links and the search

    @Test func aLinkInTheBookHasAWayBack() async throws {
        let world = try await world()
        defer { world.window.isHidden = true }
        let reader = try await world.opened()
        reader.go(to: reader.book.contents[2])
        #expect(try await becomes { reader.isReady && reader.place.chapter == 1 })
        let place = reader.place
        #expect(reader.waysBack.isEmpty)
        // A click the page gets as from a finger: its own scripts can't make one, they never run.
        let _: Bool? = try await ask(reader, "document.querySelector('a').click()")
        #expect(try await becomes { reader.isReady && reader.place.chapter == 2 })
        #expect(reader.waysBack == [place] && reader.place.letter > 500)
        try await expect(world.window, says: ["The lamp was borrowed", "Back"])
        reader.goBack()
        #expect(try await becomes { reader.isReady && reader.place == place })
        #expect(reader.waysBack.isEmpty)
    }

    /// The script counts letters as the search does, whatever the page is made of.
    @Test(arguments: [false, true]) func whatIsFoundIsMarkedOnItsPage(hasMistakes: Bool) async throws {
        var book = coast
        let odd = "<p>Caf&#233; \u{1F30A} a<!-- lamp -->b &amp; <svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'><text>lamp</text></svg><img src='x.png' alt=''/> so\u{AD}fa <![CDATA[1 < 2]]></p><style>p{}</style><p style='display:none'>hidden</p>"
        book.chapters[1].body = (hasMistakes ? "<p>It&nbsp;was<br>" + odd.replacing("<![CDATA[1 < 2]]>", with: "") : odd) + book.chapters[1].body
        let world = try await world(book)
        defer { world.window.isHidden = true }
        let reader = try await world.opened()
        for (words, expected) in [("the LAMP", "the lamp"), ("sentence 47 goes", "sentence 47 goes"), ("sofa", "so\u{AD}fa")] {
            var hits: [EbookHit] = []
            for await found in reader.book.hits(for: words) { hits += found }
            let hit = try #require(hits.first { $0.place.chapter == 1 })
            reader.go(to: hit)
            try await Task.sleep(for: .milliseconds(100))
            #expect(try await becomes { reader.isReady && reader.place == hit.place })
            try await Task.sleep(for: .milliseconds(200))
            let marked: String? = try await ask(reader, "return [...CSS.highlights.get('found')].map(r => r.toString()).join('|')")
            #expect(marked == expected)
            #expect(try await showsItsPlace(reader))
        }
    }

    @Test func theSearchFollowsTheTyping() async throws {
        let search = EbookSearch(try Ebook(ZipArchive(coast.data)))
        search.words = "sentence"
        search.words = "the lamp"
        #expect(search.isLooking)
        #expect(try await becomes { !search.isLooking })
        #expect(search.hits.map(\.place.chapter) == [1, 2])
        search.words = " "
        #expect(search.hits.isEmpty && !search.isLooking)
    }

    // MARK: A book that means harm

    /// A page that tries to fetch in every way there is, each from a port of its own. `away` gives the address for one.
    private static let ways: [String: (head: (String) -> String, body: (String) -> String)] = [
        "picture": ({ _ in "" }, { #"<img src="\#($0)/a.png"/>"# }),
        "picture in a style": ({ #"<style>body { background: url("\#($0)/a.png"); }</style>"# }, { _ in "" }),
        "picture in a drawing": ({ _ in "" }, { #"<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"><image href="\#($0)/a.png" width="9" height="9"/></svg>"# }),
        "script": ({ #"<script src="\#($0)/a.js"></script>"# }, { _ in "" }),
        "script's call": ({ _ in "" }, { #"<script>fetch("\#($0)/a")</script>"# }),
        "frame": ({ _ in "" }, { #"<iframe src="\#($0)/a.html"></iframe>"# }),
        "font": ({ #"<style>@font-face { font-family: F; src: url("\#($0)/a.ttf"); } p { font-family: F; }</style>"# }, { _ in "" }),
        "style sheet": ({ #"<link rel="stylesheet" href="\#($0)/a.css"/>"# }, { _ in "" }),
        "import": ({ #"<style>@import url("\#($0)/a.css");</style>"# }, { _ in "" }),
        "object": ({ _ in "" }, { #"<object data="\#($0)/a.html"></object>"# }),
        "film's picture": ({ _ in "" }, { #"<video poster="\#($0)/a.png"></video>"# }),
        "connection": ({ #"<link rel="preconnect" href="\#($0)"/>"# }, { _ in "" }),
        "other page": ({ #"<meta http-equiv="refresh" content="0;url=\#($0)/a.html"/>"# }, { _ in "" }),
    ]

    enum Guarded: CaseIterable { case byTheReader, byTheRulesAlone, byThePolicyAlone }

    /// First in a web view without a guard, where each of them gets through, or a count of none would prove nothing. Then as the reader
    /// shows it, and with each of the two guards alone.
    @Test(arguments: Guarded.allCases) func nothingIsFetchedFromTheNetwork(guarded: Guarded) async throws {
        var listeners: [String: Listener] = [:]
        for way in Self.ways.keys { listeners[way] = try await Listener() }
        func address(_ way: String) -> String { "https://localhost:\(listeners[way]!.port)" }
        for (way, page) in Self.ways {
            let bare = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
            bare.loadHTMLString(MadeUpEbook.page("A", "<p>Words</p>" + page.body(address(way)), head: page.head(address(way))), baseURL: nil)
            #expect(try await becomes { listeners[way]!.count > 0 }, "\(way) is never fetched, so this test proves nothing of it")
            bare.stopLoading()
        }
        // What is still on its way.
        try await Task.sleep(for: .seconds(2))
        let before = listeners.mapValues(\.count)

        var book = coast
        // The way to another page is the navigation's to refuse, not the guards', and a connection made ahead is the rules': the policy lets it by.
        let ways = Self.ways.filter { guarded == .byTheReader || $0.key != "other page" && (guarded == .byTheRulesAlone || $0.key != "connection") }
        book.chapters[0].head = ways.map { $1.head(address($0)) }.joined() + #"<link rel="stylesheet" href="own.css"/>"#
        book.chapters[0].body = "<p>Harmless words.</p>" + ways.map { $1.body(address($0)) }.joined()
        // The book's own style sheet tries it too.
        book.files["own.css"] = Data(#"@import url("\#(address("import"))/b.css"); p { background: url("\#(address("picture"))/b.png"); }"#.utf8)
        if guarded == .byTheReader {
            let world = try await world(book)
            defer { world.window.isHidden = true }
            let reader = try await world.opened()
            try await expect(world.window, says: ["Harmless words"])
            try await Task.sleep(for: .seconds(3))
            #expect(reader.isReady && !reader.hasFailed && reader.view.url?.scheme == EbookFiles.scheme)
        } else {
            let files = EbookFiles(try Ebook(ZipArchive(book.data))), setup = EbookGuard.configuration(files: files, rules: try await EbookGuard.rules())
            if guarded == .byThePolicyAlone { setup.userContentController.removeAllContentRuleLists() }
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: setup)
            if guarded == .byTheRulesAlone {
                view.loadHTMLString(MadeUpEbook.page("A", book.chapters[0].body, head: book.chapters[0].head), baseURL: nil)
            } else {
                view.load(URLRequest(url: EbookFiles.url(of: "OEBPS/one.xhtml")))
            }
            #expect(try await becomes { !view.isLoading })
            try await Task.sleep(for: .seconds(3))
            let text = try await view.callAsyncJavaScript("return document.body.textContent", arguments: [:], in: nil, contentWorld: .world(name: "test")) as? String
            #expect(text?.contains("Harmless words") == true)
        }
        for (way, count) in before { #expect(listeners[way]!.count == count, "\(way)") }
    }

    @Test func noScriptOfTheBookRuns() async throws {
        var book = coast
        book.chapters[0].body = #"<p id="a">Still here.</p><img src="gone.png" onerror="document.body.textContent = 'RAN'"/><svg xmlns="http://www.w3.org/2000/svg" onload="document.body.textContent = 'RAN'"></svg><script>document.body.textContent = "RAN"</script><script src="own.js"></script><a href="javascript:document.body.textContent='RAN'">x</a>"#
        book.files["own.js"] = Data("document.body.textContent = 'RAN'".utf8)
        let world = try await world(book)
        defer { world.window.isHidden = true }
        let reader = try await world.opened()
        let _: Bool? = try await ask(reader, "document.querySelector('a').click()")
        try await Task.sleep(for: .milliseconds(700))
        let text: String? = try await ask(reader, "return document.body.textContent")
        #expect(text?.hasPrefix("Still here.") == true && reader.isReady && reader.view.configuration.websiteDataStore.isPersistent == false)
        // Our own script is out of the page's reach.
        let seen = try await reader.view.callAsyncJavaScript("return typeof reader", arguments: [:], in: nil, contentWorld: .page) as? String
        #expect(seen != "object")
    }

    /// A frame, another file of the archive, a file of the device's: none comes into the window.
    @Test func thePagesLeadNowhereElse() async throws {
        var book = coast
        book.chapters[0].body += #"<iframe src="two.xhtml"></iframe><a href="file:///etc/hosts">f</a><a href="../../../etc/hosts">u</a><a href="tel:5550100">t</a><a href="unfold-ebook://book/META-INF/container.xml">c</a>"#
        let world = try await world(book)
        defer { world.window.isHidden = true }
        let reader = try await world.opened(), url = reader.view.url
        for index in 0..<4 {
            let _: Bool? = try await ask(reader, "document.querySelectorAll('a')[\(index)].click()")
            try await Task.sleep(for: .milliseconds(200))
            #expect(reader.view.url == url && reader.place.chapter == 0 && reader.waysBack.isEmpty && reader.isReady)
        }
        let frame: Bool? = try await ask(reader, "return document.querySelector('iframe').contentDocument?.body?.textContent.includes('Water') ?? false")
        #expect(frame == false)
        #expect(EbookFiles.path(of: EbookFiles.url(of: "a b/ü?.xhtml")) == "a b/ü?.xhtml")
    }

    /// Styles that want the page for themselves.
    @Test func theBooksStylesDoNotBreakThePages() async throws {
        var book = coast
        for index in book.chapters.indices {
            book.chapters[index].head = "<style>html{overflow:hidden!important;height:50px!important;columns:5!important} body{position:fixed!important;width:3000px!important;margin:200px!important;height:10px!important;color:#000!important} p{font-size:14px}</style><meta name=\"viewport\" content=\"width=3000\"/>"
        }
        let world = try await world(book)
        defer { world.window.isHidden = true }
        let reader = try await world.opened()
        #expect(reader.pageCount > 4)
        try await turned(reader) { reader.next() }
        try await expect(world.window, says: ["Gate sentence", "Page 2 of"])
        #expect(reader.view.scrollView.contentSize.width == CGFloat(reader.pageCount) * reader.view.bounds.width)
    }

    // MARK: What can't be shown, and sharing

    @Test func whatCannotBeShownSaysWhyAndOffersToShare() async throws {
        var protected = coast, fixed = coast
        protected.extra["META-INF/license.lcpl"] = Data("{}".utf8)
        fixed.metadata = #"<meta property="rendition:layout">pre-paginated</meta>"#
        for (data, reason, hasRetry) in [(protected.data, "copy-protected", false), (fixed.data, "pages of a fixed size", false), (Data("<html>".utf8), "may be damaged", true)] {
            let world = try await world(data)
            world.showEbook()
            try await expect(world.window, says: ["Can't Open the Ebook", reason, "Share"] + (hasRetry ? ["Try Again"] : []), not: hasRetry ? [] : ["Try Again"])
            world.window.isHidden = true
        }
    }

    /// An EPUB opens here, and a format nobody here reads goes to another app.
    @Test func aTapOnTheRowOpensTheReader() async throws {
        let epub = BookFile(id: "5", name: "Coast.epub", format: .epub, size: 0), mobi = BookFile(id: "6", name: "Coast.mobi", format: .mobi, size: 0)
        #expect(epub.opensHere && !mobi.opensHere && !BookFile(id: "7", name: "", format: .cbz, size: 0).opensHere)
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-ebook-\(UUID().uuidString)")!)
        let opened = OpenedBookFile(bookID: "b1", title: "Three Parts", file: epub, among: [epub])
        navigation.open(opened)
        #expect(navigation.file(over: .tabs).wrappedValue == opened && opened.sharedName == "Three Parts.epub")
    }

    /// The bar and the small player are there, and the book plays on.
    @Test func thePlayerIsAtItsFoot() async throws {
        let world = try await world()
        defer { world.window.isHidden = true }
        let reader = try await world.opened()
        await world.player.play("b1")
        try await expect(world.window, says: ["The Gate", "13% · 8 h 37 min left", "in this chapter"])
        try await turned(reader) { reader.next() }
        #expect(world.player.isPlaying)
        func bar(_ view: UIView) -> UINavigationBar? { view as? UINavigationBar ?? view.subviews.lazy.compactMap { bar($0) }.first }
        #expect(bar(world.window)?.buttonNames == ["Close", "Text", "Chapters", "Search", "Share"])
        await world.player.stop()
    }

    @Test func eachKindOfPageHasItsColors() async throws {
        let world = try await world()
        defer { world.window.isHidden = true }
        world.window.overrideUserInterfaceStyle = .dark
        let reader = try await world.opened()
        func colors() async throws -> [String] { try await ask(reader, "const s = getComputedStyle; return [s(document.documentElement).backgroundColor, s(document.querySelector('p')).color]") ?? [] }
        let dark = ["rgb(17, 17, 19)", "rgb(230, 227, 220)"]
        #expect(try await colors() == dark)
        world.app.ebooks.pages = .paper
        try await Task.sleep(for: .milliseconds(700))
        #expect(try await colors() == ["rgb(246, 238, 221)", "rgb(58, 46, 32)"])
        // The system's mode again, which it did not go back to.
        world.app.ebooks.pages = .automatic
        try await Task.sleep(for: .milliseconds(700))
        #expect(try await colors() == dark)
        world.window.overrideUserInterfaceStyle = .light
        try await Task.sleep(for: .milliseconds(700))
        #expect(try await colors() == ["rgb(255, 255, 255)", "rgb(27, 27, 29)"])
        world.app.ebooks.pages = .dark
        try await Task.sleep(for: .milliseconds(700))
        #expect(try await colors() == dark)
    }
}
