import PDFKit
import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// Upright pages with their words on them: "Map of the Coast", "Who Is Who" and more.
private let words = ["Map of the Coast", "Who Is Who", "The Harbor", "The Orchard", "The Signal", "Last Page"]
private func madeUpPDF() -> Data {
    let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    return UIGraphicsPDFRenderer(bounds: page).pdfData { paper in
        for word in words {
            paper.beginPage()
            (word as NSString).draw(at: CGPoint(x: 72, y: 90), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 44)])
        }
    }
}

/// One book, with what comes beside its audio.
final class FilesServer: HTTPTransport, @unchecked Sendable {
    enum Answer { case file(Data), refused, offline }
    private let lock = NSLock()
    private var files: [(ino: String, name: String)]
    private var answer = Answer.file(madeUpPDF())
    private let hasAudio: Bool, isFinished: Bool
    init(_ files: (ino: String, name: String)..., hasAudio: Bool = true, isFinished: Bool = false) {
        self.files = files
        self.hasAudio = hasAudio
        self.isFinished = isFinished
    }
    func give(_ new: Answer) { lock.withLock { answer = new } }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let path = request.url?.path() ?? "", answer = lock.withLock { self.answer }
        func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
        if case .offline = answer { throw URLError(.notConnectedToInternet) }
        if path.contains("/ebook/") {
            guard case .file(let data) = answer else { return HTTPResponse(status: 404, body: Data()) }
            return HTTPResponse(status: 200, body: data)
        }
        let rows = files.map { #"{"ino":"\#($0.ino)","fileType":"ebook","metadata":{"filename":"\#($0.name)","ext":".\#($0.name.split(separator: ".").last!)","size":4000000}}"# }
        let item = #"{"id":"b1","libraryFiles":[\#(rows.joined(separator: ","))],"media":{"metadata":{"title":"Three Parts","authorName":"Ben Example"},\#(hasAudio ? #""duration":36000"# : #""duration":0,"numTracks":0,"audioFiles":[],"tracks":[],"ebookFile":null"#)}}"#
        if path == "/api/libraries" { return ok(#"{"libraries":[{"id":"lib","name":"Audiobooks","mediaType":"book"}]}"#) }
        if path == "/api/me" { return ok(#"{"mediaProgress":[{"libraryItemId":"b1","currentTime":\#(hasAudio ? 5000 : 0),"duration":\#(hasAudio ? 36000 : 0),"isFinished":\#(isFinished)}]}"#) }
        if path.hasSuffix("/items-in-progress") { return ok(#"{"libraryItems":[\#(item)]}"#) }
        if path.hasSuffix("/items") { return ok(#"{"results":[\#(item)],"total":1}"#) }
        if path.hasSuffix("/play") {
            return ok(#"{"id":"s1","libraryItemId":"b1","displayTitle":"Three Parts","currentTime":5000,"duration":36000,"audioTracks":[{"index":1,"duration":36000}],"libraryItem":\#(item)}"#)
        }
        if path == "/api/items/b1" { return ok(item) }
        return HTTPResponse(status: path.contains("/session/") ? 200 : 404, body: Data("{}".utf8))
    }
}

@MainActor
@Suite(.serialized)
struct BookFileAppTests {
    @MainActor private struct World {
        let app: AppModel
        let library: LibraryModel
        let player: Player
        let client: ABSClient
        let window: UIWindow

        func show(_ page: some View) {
            window.rootViewController = UIHostingController(rootView: page.environment(app))
            window.makeKeyAndVisible()
        }

        func showPDF(_ ino: String = "77") {
            let pdf = OpenedBookFile(bookID: "b1", title: "Three Parts", file: BookFile(id: ino, name: "Map.pdf", format: .pdf, size: 4_000_000), among: [])
            show(PDFScreen(pdf: pdf, library: library, player: player, client: client, store: app.downloadStore) {})
        }

        var pages: FittedPDFView? {
            func find(_ view: UIView) -> FittedPDFView? { view as? FittedPDFView ?? view.subviews.lazy.compactMap { find($0) }.first }
            return find(window)
        }

        /// Counted from 0.
        var page: Int? { pages.flatMap { view in view.currentPage.flatMap { view.document?.index(for: $0) } } }
    }

    /// A closed phone's window but for a few points: UIKit takes the exact size of the screen for the whole scene's.
    private func close(_ window: UIWindow) {
        window.frame = CGRect(x: 0, y: 0, width: 460, height: 670)
        window.traitOverrides.horizontalSizeClass = .compact
    }

    private func world(_ server: FilesServer) async throws -> World {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: store) { SilentEngine() }
        await app.start()
        let library = try #require(app.library)
        await library.load()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        return World(app: app, library: library, player: try #require(app.player), client: try #require(app.client), window: UIWindow(windowScene: scene))
    }

    private func bookPage(_ files: (ino: String, name: String)..., says wanted: [String], not unwanted: [String] = [],
                          at place: SourceLocation = #_sourceLocation) async throws {
        let server = switch files.count {
        case 0: FilesServer()
        case 1: FilesServer(files[0])
        default: FilesServer(files[0], files[1])
        }
        let world = try await world(server)
        defer { world.window.isHidden = true }
        // As tall as the whole page.
        world.window.frame.size.height = 1100
        world.show(BookView(bookID: "b1", player: world.player, client: world.client) {})
        try await expect(world.window, says: wanted, not: unwanted, at: place)
    }

    /// Another app got an ebook as "extra-18488.epub", the name it has on the device.
    @Test func anotherAppGetsAnEbookUnderTheBooksTitle() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "extra-7.epub")
        try Data([1, 2, 3]).write(to: url)
        let shared = SharedFile(url: url, name: "Three Parts.epub")
        // Twice: a sheet may ask again.
        for _ in 1...2 {
            #expect(shared.named.lastPathComponent == "Three Parts.epub")
            #expect(try Data(contentsOf: shared.named) == Data([1, 2, 3]))
        }
    }

    @Test func aBooksPageHasARowForEachFile() async throws {
        try await bookPage(says: ["Three Parts", "Mark as Finished"], not: ["Comes with"])
        try await bookPage(("77", "Map.pdf"), says: ["Comes with this book", "PDF · 4 MB"], not: ["Map.pdf"])
        try await bookPage(("77", "Map.pdf"), ("5", "Three Parts.epub"), says: ["Comes with this book", "Map.pdf", "Three Parts.epub", "PDF · 4 MB", "EPUB · 4 MB"])
    }

    /// Its PDF is marked as supplementary and no main ebook is named.
    @Test(arguments: [false, true]) func aBookWithOnlyAPDFIsRead(isFinished: Bool) async throws {
        let world = try await world(FilesServer(("77", "Map.pdf"), hasAudio: false, isFinished: isFinished))
        defer { world.window.isHidden = true }
        world.window.frame.size.height = 1100
        world.show(BookView(bookID: "b1", player: world.player, client: world.client) {})
        try await expect(world.window, says: ["Read", isFinished ? "PDF · 4 MB · Finished" : "PDF · 4 MB", "Download", isFinished ? "Mark as Not Finished" : "Mark as Finished"],
                         not: ["Listen Again", "Play", "Starts at", "Comes with this book", "Up Next", "0 min"])
    }

    @Test func thePlayerKnowsThePDF() async throws {
        let world = try await world(FilesServer(("77", "Map.pdf"), ("5", "Three Parts.epub")))
        await world.player.play("b1")
        #expect(world.player.session?.extras.filter(\.isPDF).map(\.id) == ["77"])
        await world.player.stop()
    }

    /// One page on a closed phone, two beside each other on an open one lying on its side, and the same page after.
    @Test func itFitsTheWindowAndKeepsThePage() async throws {
        let world = try await world(FilesServer(("77", "Map.pdf")))
        defer { world.window.isHidden = true }
        close(world.window)
        world.showPDF()
        #expect(try await becomes { world.pages?.displayMode == .singlePageContinuous })
        try await expect(world.window, says: ["Map of the Coast"])
        let view = try #require(world.pages), third = try #require(view.document?.page(at: 2))
        view.go(to: third)
        #expect(try await becomes { world.page == 2 })
        world.window.open()
        #expect(try await becomes { view.displayMode == .twoUpContinuous })
        try await expect(world.window, says: ["The Harbor", "The Orchard"])
        let whole = third.bounds(for: view.displayBox).height * view.scaleFactor
        #expect(whole <= view.bounds.height, "\(whole) of \(view.bounds.height)")
        close(world.window)
        #expect(try await becomes { view.displayMode == .singlePageContinuous })
        try await expect(world.window, says: ["The Harbor"], not: ["Who Is Who"])
    }

    /// The second of two pages beside each other is still the one looked at when they part.
    @Test func theSecondOfTwoPagesIsKept() async throws {
        let world = try await world(FilesServer(("77", "Map.pdf")))
        defer { world.window.isHidden = true }
        close(world.window)
        world.showPDF()
        #expect(try await becomes { world.page == 0 })
        let view = try #require(world.pages)
        view.go(to: try #require(view.document?.page(at: 3)))
        #expect(try await becomes { world.page == 3 })
        world.window.open()
        #expect(try await becomes { view.displayMode == .twoUpContinuous })
        try await Task.sleep(for: .milliseconds(500))
        close(world.window)
        #expect(try await becomes { view.displayMode == .singlePageContinuous && world.page == 3 })
    }

    @Test func itOpensAtThePageItWasLeftAt() async throws {
        let world = try await world(FilesServer(("77", "Map.pdf")))
        defer { world.window.isHidden = true }
        close(world.window)
        world.showPDF()
        #expect(try await becomes { world.page == 0 })
        try await Task.sleep(for: .milliseconds(500))
        let view = try #require(world.pages)
        view.go(to: try #require(view.document?.page(at: 3)))
        let file = BookFile(id: "77", name: "", format: .pdf, size: 0), places = PDFPlaces(store: world.app.downloadStore)
        #expect(try await becomes { places.page(of: file, in: "b1") == 3 })
        world.show(Color.clear)
        #expect(try await becomes { world.pages == nil })
        world.showPDF()
        try await expect(world.window, says: ["The Orchard"], not: ["Map of the Coast"])
        // Signing out forgets the page, and what was fetched to look at.
        let opened = world.app.downloadStore.openedFolder
        #expect(FileManager.default.fileExists(atPath: opened.path(percentEncoded: false)))
        await world.app.signOut()
        #expect(places.page(of: file, in: "b1") == 0 && !FileManager.default.fileExists(atPath: opened.path(percentEncoded: false)))
    }

    @Test func whatCannotBeOpenedSaysWhy() async throws {
        let server = FilesServer(("77", "Map.pdf")), world = try await world(server)
        defer { world.window.isHidden = true }
        for (answer, reason) in [(FilesServer.Answer.refused, "doesn't have this file"), (.offline, "Can't reach the server"), (.file(Data("<html>".utf8)), "can't be read")] {
            server.give(answer)
            world.showPDF()
            try await expect(world.window, says: ["Can't Open the PDF", reason, "Try Again"])
            world.show(Color.clear)
            #expect(try await becomes { world.pages == nil })
        }
    }

    /// The book goes on below the pages.
    @Test func thePlayerIsAtItsFoot() async throws {
        let world = try await world(FilesServer(("77", "Map.pdf")))
        defer { world.window.isHidden = true }
        close(world.window)
        world.showPDF()
        try await expect(world.window, says: ["Map of the Coast"], not: ["left"])
        await world.player.play("b1")
        try await expect(world.window, says: ["Map of the Coast", "13% · 8 h 37 min left"])
        #expect(world.player.isPlaying)
        await world.player.stop()
    }

    /// Not under the name it has here.
    @Test func anotherAppGetsAnEbookUnderTheBooksTitle() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "extra-5.epub")
        try Data("book".utf8).write(to: url)
        let provider = try #require(SharedFile(url: url, name: "Three Parts.epub").provider)
        let name = await withCheckedContinuation { done in
            _ = provider.loadFileRepresentation(for: .epub) { file, _, _ in done.resume(returning: file?.lastPathComponent) }
        }
        #expect(name == "Three Parts.epub")
    }

    @Test(arguments: [("https://www.example.com/map", true), ("http://www.example.com", true), ("tel:5550100", false), ("file:///etc/hosts", false),
                      ("unfold://book/b1", false), ("https:", false)])
    func onlyAWebAddressOpens(link: String, opens: Bool) throws {
        #expect(PDFLinks.mayOpen(try #require(URL(string: link))) == opens)
    }

    /// It lies over what it was opened from, and only there.
    @Test func itHasOnePlaceOverThePagesAndThePlayer() {
        let navigation = Navigation(defaults: UserDefaults(suiteName: "unfold-pdf-\(UUID().uuidString)")!)
        let pdf = OpenedBookFile(bookID: "b1", title: "Three Parts", file: BookFile(id: "77", name: "Map.pdf", format: .pdf, size: 0), among: [])
        navigation.open(pdf)
        #expect(navigation.file(over: .tabs).wrappedValue == pdf && navigation.file(over: .player).wrappedValue == nil && navigation.isCovered)
        // The bar at its foot leads to the player, once the PDF is gone.
        navigation.openPlayer(isWide: false)
        #expect(navigation.file == nil && navigation.nowPlaying == nil)
        navigation.fileClosed(isWide: false)
        #expect(navigation.nowPlaying != nil)
        navigation.open(pdf)
        #expect(navigation.file(over: .player).wrappedValue == pdf && navigation.file(over: .tabs).wrappedValue == nil)
        let first = navigation.nowPlaying?.id
        navigation.openPlayer(isWide: false)
        navigation.fileClosed(isWide: false)
        #expect(navigation.nowPlaying?.id == first)
        navigation.closeEverything()
        navigation.show("b1", isLoaded: false, isWide: false)
        navigation.open(pdf)
        #expect(navigation.file(over: .bookPage).wrappedValue == pdf)
        navigation.closeEverything()
        #expect(navigation.file == nil && navigation.bookPage == nil)
    }
}
