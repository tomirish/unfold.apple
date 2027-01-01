import Foundation
import Testing
@testable import UnfoldKit

private let map = BookFile(id: "77", name: "Map.pdf", format: .pdf, size: 4_000_000)
private let pdf = Data("%PDF-1.4 made up".utf8)

private func client(_ net: some HTTPTransport) -> ABSClient {
    ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net), transport: net)
}

/// A row as Audiobookshelf 3.0.1 sends it.
private func row(_ ino: String, _ name: String, ext: String? = nil, size: Int = 4_000_000, isSupplementary: Bool? = true) -> [String: Any] {
    ["ino": ino, "isSupplementary": isSupplementary ?? NSNull(), "fileType": "ebook",
     "metadata": ["filename": name, "ext": ext ?? "." + (name.split(separator: ".").last ?? ""), "path": "/audiobooks/\(name)", "size": size]]
}

/// The recorded book with these files beside its audio.
private func item(_ rows: [[String: Any]], main: [String: Any]? = nil) throws -> Data {
    var item = try #require(try JSONSerialization.jsonObject(with: Fixture.data("item-expanded")) as? [String: Any])
    item["libraryFiles"] = (item["libraryFiles"] as? [Any] ?? []) + rows
    var media = try #require(item["media"] as? [String: Any])
    media["ebookFile"] = main ?? NSNull()
    item["media"] = media
    return try JSONSerialization.data(withJSONObject: item)
}

private func book(_ rows: [[String: Any]], main: [String: Any]? = nil) async throws -> Book {
    let data = try item(rows, main: main)
    return try await client(FakeTransport { _ in HTTPResponse(status: 200, body: data) }).book("x")
}

struct BookFileReadingTests {
    @Test func aBookWithNothingBesideItsAudio() async throws {
        #expect(try await expandedBook().extras.isEmpty)
    }

    @Test func eachFileIsReadInTheServersOrder() async throws {
        #expect(try await book([row("77", "Map.pdf")]).extras == [map])
        let two = try await book([row("9", "Tables.PDF", size: 0), row("77", "Map.pdf", isSupplementary: nil)]).extras
        #expect(two.map(\.name) == ["Tables.PDF", "Map.pdf"] && two.allSatisfy(\.isPDF))
        #expect(two[0].detail == "PDF" && two[1].detail.hasPrefix("PDF · 4"))
    }

    /// The main ebook has a field of its own and stands among the files too.
    @Test func theMainEbookCountsOnce() async throws {
        let main: [String: Any] = ["ino": "5", "ebookFormat": "epub", "metadata": ["filename": "Book.epub", "ext": ".epub", "size": 3_000_000]]
        let extras = try await book([row("77", "Map.pdf"), row("5", "Book.epub", isSupplementary: false)], main: main).extras
        #expect(extras.map(\.id) == ["5", "77"] && extras.map(\.format) == [.epub, .pdf])
        #expect(try await book([], main: main).extras.map(\.format) == [.epub])
    }

    /// The audio and pictures are no such files, and one odd row takes nothing from the rest.
    @Test func whatIsNoEbookIsLeftOut() async throws {
        let picture: [String: Any] = ["ino": "8", "fileType": "image", "metadata": ["filename": "cover.pdf", "ext": ".pdf"]]
        #expect(try await book([picture, ["ino": 12], ["fileType": "ebook"], row("3", "notes.txt"), row("77", "Map.pdf")]).extras == [map])
    }

    /// The server's name is only shown. Where the file lies comes from its number, and a number that is a path is refused.
    @Test func aNameFromTheServerIsNeverAPath() async throws {
        let found = try await book([row("77", "../../../Library/manifest.json\u{202E}\n.pdf", ext: ".pdf"), row("../../up", "Up.pdf"), row("", "No.pdf")]).extras
        let file = try #require(found.first)
        #expect(found.count == 1 && file.fileName == "extra-77.pdf")
        #expect(!file.name.unicodeScalars.contains("\n") && !file.name.unicodeScalars.contains("\u{202E}"))
        #expect(BookFile.isOne(file.fileName) && !BookFile.isOne("track-1.mp3"))
    }

    /// Another app gets it under the book's title.
    @Test func itIsSharedUnderTheBooksTitle() {
        let file = BookFile(id: "1", name: "Maps 1/2.PDF", format: .pdf, size: 0)
        #expect(file.sharedName(title: "Three Parts: One", isOnly: true) == "Three Parts- One.pdf")
        #expect(file.sharedName(title: "Three Parts", isOnly: false) == "Three Parts - Maps 1-2.pdf")
        #expect(file.sharedName(title: "../../\u{202E}up\n", isOnly: true) == "up.pdf")
        #expect(file.sharedName(title: "..", isOnly: true) == "extra-1.pdf")
        #expect(file.sharedName(title: String(repeating: "\u{6771}", count: 300), isOnly: true).utf8.count <= 204)
    }

    @Test func thePlayerKnowsThemToo() throws {
        var play = try #require(try JSONSerialization.jsonObject(with: Fixture.data("play")) as? [String: Any])
        #expect(try JSONDecoder().decode(PlaybackSession.self, from: Fixture.data("play")).extras.isEmpty)
        play["libraryItem"] = try JSONSerialization.jsonObject(with: item([row("77", "Map.pdf")]))
        let session = try JSONDecoder().decode(PlaybackSession.self, from: JSONSerialization.data(withJSONObject: play))
        #expect(session.extras == [map] && session.starting(at: 5).extras == [map])
        // An odd one costs no play.
        play["libraryItem"] = ["id": 5]
        #expect(try JSONDecoder().decode(PlaybackSession.self, from: JSONSerialization.data(withJSONObject: play)).extras.isEmpty)
    }
}

/// The recorded book as the server sends one without audio.
private func silentBook(_ rows: [[String: Any]], main: [String: Any]? = nil) async throws -> Book {
    var item = try #require(try JSONSerialization.jsonObject(with: item(rows, main: main)) as? [String: Any])
    var media = try #require(item["media"] as? [String: Any])
    media.merge(["audioFiles": [Any](), "tracks": [Any](), "chapters": [Any](), "numTracks": 0, "duration": 0]) { $1 }
    item["media"] = media
    let data = try JSONSerialization.data(withJSONObject: item)
    return try await client(FakeTransport { _ in HTTPResponse(status: 200, body: data) }).book("x")
}

struct BookKindTests {
    private let main: [String: Any] = ["ino": "77", "ebookFormat": "pdf", "metadata": ["filename": "Map.pdf", "ext": ".pdf", "size": 4_000_000]]

    @Test func aBookIsWhatItHas() async throws {
        #expect(try await expandedBook().kind == .audio)
        #expect(try await book([row("5", "Book.epub")]).kind == .audio)
        #expect(try await book([row("77", "Map.pdf")]).kind == .audioAndPDF)
        #expect(try await silentBook([row("77", "Map.pdf", isSupplementary: false)], main: main).kind == .pdf)
        #expect(try await silentBook([row("5", "Book.epub")]).kind == .other)
        #expect(try await silentBook([]).kind == .other)
    }

    /// Marked as supplementary, with no main ebook.
    @Test func aSupplementaryPDFIsFoundToo() async throws {
        let book = try await silentBook([row("77", "Map.pdf", isSupplementary: true)])
        #expect(book.kind == .pdf && book.extras == [map])
    }

    /// Either way of saying it is enough, and a server that says neither goes by the length.
    @Test(arguments: [(#""numTracks":0,"duration":0"#, BookKind.pdf), (#""audioFiles":[],"duration":0"#, .pdf), (#""numTracks":2,"duration":60"#, .audioAndPDF),
                      (#""audioFiles":[{"index":1}],"duration":60"#, .audioAndPDF), (#""duration":60"#, .audioAndPDF), (#""duration":0"#, .pdf)])
    func noAudioIsReadFromWhatTheServerSays(says: String, kind: BookKind) throws {
        let json = #"{"id":"b","libraryFiles":[{"ino":"77","fileType":"ebook","metadata":{"filename":"Map.pdf","ext":".pdf"}}],"media":{"metadata":{},\#(says)}}"#
        #expect(try JSONDecoder().decode(RawItem.self, from: Data(json.utf8)).book.kind == kind)
    }

    /// The lists send no files, only the main ebook's kind.
    @Test func aListTellsAPDFFromABookThatLostItsAudio() throws {
        func summary(_ media: String) throws -> BookSummary {
            try JSONDecoder().decode(RawItem.self, from: Data(#"{"id":"b","media":{"metadata":{},\#(media)}}"#.utf8)).summary
        }
        let pdf = try summary(#""numTracks":0,"duration":0,"ebookFormat":"pdf""#), lost = try summary(#""numTracks":0,"duration":0"#)
        #expect(pdf.isPDF && !pdf.isPlayable && !lost.isPDF && !lost.isPlayable)
        let both = try summary(#""numTracks":1,"duration":60,"ebookFormat":"pdf""#)
        #expect(!both.isPDF && both.isPlayable)
    }
}

/// A PDF with no audio is a download of its own: it is what the download waits for and fails with.
@MainActor
struct PDFOnlyDownloadTests {
    private let store = tempStore()
    private let fetcher = FakeFileFetcher()
    private let model: DownloadsModel
    private let api = client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) })

    init() { model = DownloadsModel(store: store, fetcher: fetcher, retryAfter: .zero) }

    @Test func itIsThereOnceThePDFIs() async throws {
        let book = try await silentBook([row("77", "Map.pdf"), row("5", "Book.epub")])
        await model.download(book, client: api)
        #expect(await fetcher.started.map(\.fileName) == ["extra-77.pdf"])
        model.fileProgress(bookID: book.id, fileName: "extra-77.pdf", fraction: 0.5)
        #expect(model.state(of: book.id) == .downloading(0.5))
        // Unfold opened anew still knows what it waits for.
        #expect(DownloadsModel(store: store, fetcher: FakeFileFetcher()).state(of: book.id) == .downloading(0))
        try pdf.write(to: store.fileURL(for: book.id, name: "extra-77.pdf"))
        model.fileFinished(bookID: book.id, fileName: "extra-77.pdf")
        let saved = try #require(model.downloaded.first)
        #expect(model.isDownloaded(book.id) && saved.kind == .pdf && saved.summary.isPDF && !saved.summary.isPlayable)
        // It opens from here, and the car, which can only play, doesn't offer it.
        let offline = client(FakeTransport { _ in throw URLError(.notConnectedToInternet) })
        let opened = OpenedFile(map, of: book.id, store: store, client: offline)
        await opened.open()
        #expect(opened.state == .ready(store.fileURL(for: book.id, name: "extra-77.pdf")))
        #expect(CarListing.downloads(model.downloaded, CarFacts(progress: [:], speed: { _ in 1 }, here: [book.id], isOffline: true), limit: 9).isEmpty)
    }

    @Test func oneThatTheServerRefusesFailsTheDownload() async throws {
        let book = try await silentBook([row("77", "Map.pdf")])
        await model.download(book, client: api)
        await model.fileFailed(bookID: book.id, fileName: "extra-77.pdf", problem: .stopped)
        #expect(await fetcher.started.count == 2)
        await model.fileFailed(bookID: book.id, fileName: "extra-77.pdf", problem: .server(404))
        guard case .failed = model.state(of: book.id) else { Issue.record("\(model.state(of: book.id))"); return }
        #expect(model.downloaded.isEmpty)
    }

    @Test func aBookWithNothingToKeepSaysSo() async throws {
        let book = try await silentBook([row("5", "Book.epub")])
        await model.download(book, client: api)
        #expect(model.state(of: book.id) == .failed("This book has no files to download."))
    }
}

/// The PDFs of a download: they come with it, and it never waits for one or fails with it.
@MainActor
struct DownloadedPDFTests {
    private let store = tempStore()
    private let fetcher = FakeFileFetcher()
    private let model: DownloadsModel

    init() { model = DownloadsModel(store: store, fetcher: fetcher, retryAfter: .zero) }

    private func arrive(_ name: String, of id: String) throws {
        try pdf.write(to: store.fileURL(for: id, name: name))
        model.fileFinished(bookID: id, fileName: name)
    }

    private func arriveAudio(of id: String) throws { for n in 1...3 { try arrive("track-\(n).mp3", of: id) } }

    private var started: [String] { get async { await fetcher.started.map(\.fileName) } }

    @Test func itComesWithTheAudioAndTheBookIsThereWithoutIt() async throws {
        let book = try await book([row("77", "Map.pdf"), row("5", "Book.epub")])
        await model.download(book, client: client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }))
        // An ebook is for another app, so it is fetched when it is asked for.
        #expect(await started == ["track-1.mp3", "track-2.mp3", "track-3.mp3", "extra-77.pdf"])
        let job = try #require(await fetcher.started.last)
        #expect(job.url.absoluteString == "https://books.example.com/api/items/\(book.id)/ebook/77")
        model.fileProgress(bookID: book.id, fileName: "extra-77.pdf", fraction: 1)
        #expect(model.state(of: book.id) == .downloading(0))
        try arriveAudio(of: book.id)
        #expect(model.isDownloaded(book.id) && store.book(book.id)?.extras?.count == 2)
        let audio = store.size(of: try #require(store.book(book.id)))
        try arrive("extra-77.pdf", of: book.id)
        #expect(model.isDownloaded(book.id))
        #expect(store.size(of: try #require(store.book(book.id))) == audio + pdf.count)
        model.delete(book.id)
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: book.id).path(percentEncoded: false)))
    }

    @Test func oneThatTheServerRefusesNeverFailsTheBook() async throws {
        let book = try await book([row("77", "Map.pdf")]), api = client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) })
        await model.download(book, client: api)
        await model.fileFailed(bookID: book.id, fileName: "extra-77.pdf", problem: .server(404))
        #expect(model.state(of: book.id) == .downloading(0))
        #expect(await fetcher.cancelled.isEmpty)
        try arriveAudio(of: book.id)
        #expect(model.isDownloaded(book.id))
        // Not each time Unfold comes to the front, but when it opens.
        await model.resume(with: api, includingFailed: false)
        #expect(await started.count == 4)
        await model.resume(with: api)
        #expect(await started.last == "extra-77.pdf")
        #expect(await started.count == 5)
    }

    @Test func aLostConnectionIsTriedAgainAndThenLeftForTheNextTime() async throws {
        let book = try await book([row("77", "Map.pdf")]), api = client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) })
        await model.download(book, client: api)
        try arriveAudio(of: book.id)
        for _ in 0..<6 { await model.fileFailed(bookID: book.id, fileName: "extra-77.pdf", problem: .stopped) }
        #expect(model.isDownloaded(book.id))
        let tries = await started.count
        await model.resume(with: api, includingFailed: false)
        #expect(await started.count == tries + 1)
    }

    @Test func aTokenThatRanOutIsReplaced() async throws {
        let book = try await book([row("77", "Map.pdf")])
        await model.download(book, client: client(FakeTransport { _ in HTTPResponse(status: 200, body: Sample.refreshBody) }))
        await model.fileFailed(bookID: book.id, fileName: "extra-77.pdf", problem: .oldToken("access-1"))
        #expect(await fetcher.tokens.last == "access-2")
        #expect(await started.last == "extra-77.pdf")
    }

    /// Downloaded by an Unfold that knew nothing of these files.
    @Test func anOldDownloadGetsItsPDFOnceThereIsAConnection() async throws {
        let old = try await expandedBook()
        try putDownloaded(old, in: store)
        let manifest = store.fileURL(for: old.id, name: "manifest.json")
        #expect(!String(decoding: try Data(contentsOf: manifest), as: UTF8.self).contains("extras"))
        model.reload()
        #expect(model.isDownloaded(old.id) && model.downloaded.first?.extras == nil)
        await model.resume(with: client(FakeTransport { _ in throw URLError(.notConnectedToInternet) }))
        #expect(model.isDownloaded(old.id) && model.downloaded.first?.extras == nil)
        let told = try item([row("77", "Map.pdf")]), net = FakeTransport { _ in HTTPResponse(status: 200, body: told) }
        await model.resume(with: client(net), includingFailed: false)
        #expect(model.downloaded.first?.extras == [map])
        #expect(await started == ["extra-77.pdf"])
        // Known now, so the server isn't asked again.
        try arrive("extra-77.pdf", of: old.id)
        let asked = net.requests.count
        await model.resume(with: client(net), includingFailed: false)
        #expect(net.requests.count == asked)
        #expect(await started.count == 1)
    }

    @Test func oneThatCameLaterIsFetchedAndOneThatWentIsTakenOff() async throws {
        let first = try await book([row("77", "Map.pdf")]), api = client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) })
        await model.download(first, client: api)
        try arriveAudio(of: first.id)
        try arrive("extra-77.pdf", of: first.id)
        await model.heard(of: first, client: api)
        #expect(await started.count == 4)
        await model.heard(of: try await book([row("78", "Map.pdf")]), client: api)
        #expect(await started.last == "extra-78.pdf")
        #expect(!FileManager.default.fileExists(atPath: store.fileURL(for: first.id, name: "extra-77.pdf").path(percentEncoded: false)))
        #expect(model.isDownloaded(first.id))
    }

    @Test func signingOutStopsItAndAnotherAccountFindsNothing() async throws {
        store.claim(for: "u1")
        let book = try await book([row("77", "Map.pdf")])
        await model.download(book, client: client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }))
        try arriveAudio(of: book.id)
        await model.cancelAll()
        #expect(await fetcher.cancelled == [book.id])
        #expect(model.isDownloaded(book.id))
        PDFPlaces(store: store).left(map, in: book.id, at: 3)
        store.claim(for: "u2")
        #expect(store.all().isEmpty && PDFPlaces(store: store).page(of: map, in: book.id) == 0)
    }

    @Test func withNoConnectionThePlayerKnowsThePDFOfADownload() async throws {
        store.claim(for: "u1")
        let book = try await book([row("77", "Map.pdf")])
        await model.download(book, client: client(FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }))
        try arriveAudio(of: book.id)
        let playback = OfflinePlayback(remote: FakeRemote(offline: true), local: FakeLocalAPI(), store: store)
        #expect(try await playback.openSession(for: book.id, device: testDevice).extras == [map])
    }
}

/// A file that is opened: out of its download, or fetched for the time being.
@MainActor
struct OpenedFileTests {
    private let store = tempStore()

    private func opened(_ net: some HTTPTransport) -> OpenedFile { OpenedFile(map, of: "b1", store: store, client: client(net)) }

    private var leftovers: Int {
        (try? FileManager.default.contentsOfDirectory(at: store.openedFolder, includingPropertiesForKeys: nil).count) ?? 0
    }

    @Test func aDownloadedOneNeedsNoConnection() async throws {
        let kept = store.fileURL(for: "b1", name: map.fileName)
        try FileManager.default.createDirectory(at: store.folder(for: "b1"), withIntermediateDirectories: true)
        try pdf.write(to: kept)
        let file = opened(FakeTransport { _ in throw URLError(.notConnectedToInternet) })
        await file.open()
        #expect(file.state == .ready(kept))
        file.close()
        #expect(FileManager.default.fileExists(atPath: kept.path(percentEncoded: false)))
    }

    @Test func anotherIsFetchedAndGoesWhenItIsClosed() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: pdf) }, file = opened(net)
        await file.open()
        guard case .ready(let url) = file.state else { return #expect(Bool(false), "\(file.state)") }
        #expect(try Data(contentsOf: url) == pdf && url.lastPathComponent == "extra-77.pdf")
        let request = try #require(net.requests.first)
        #expect(request.url?.absoluteString == "https://books.example.com/api/items/b1/ebook/77")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
        #expect(leftovers == 1)
        file.close()
        #expect(leftovers == 0 && file.state == .closed)
    }

    @Test func aTokenThatRanOutIsReplacedOnce() async {
        let net = FakeTransport { request in
            if request.path == "/auth/refresh" { return HTTPResponse(status: 200, body: Sample.refreshBody) }
            let isNew = request.value(forHTTPHeaderField: "Authorization") == "Bearer access-2"
            return HTTPResponse(status: isNew ? 200 : 401, body: pdf)
        }
        let file = opened(net)
        await file.open()
        if case .ready = file.state {} else { Issue.record("\(file.state)") }
    }

    @Test(arguments: [(400, "doesn't have this file"), (404, "doesn't have this file"), (500, "The server had a problem.")])
    func aRefusalSaysWhyAndTryAgainWorks(status: Int, words: String) async {
        let calls = Counter()
        let file = opened(FakeTransport { _ in HTTPResponse(status: calls.next() == 1 ? status : 200, body: pdf) })
        await file.open()
        guard case .failed(let reason) = file.state else { return #expect(Bool(false), "\(file.state)") }
        #expect(reason.contains(words) && leftovers == 0)
        await file.open()
        if case .ready = file.state {} else { Issue.record("\(file.state)") }
    }

    @Test func withNoConnectionItSaysSo() async {
        let file = opened(FakeTransport { _ in throw URLError(.notConnectedToInternet) })
        await file.open()
        #expect(file.state == .failed(ABSError.offline.message) && leftovers == 0)
        let full = opened(FakeTransport { _ in throw URLError(.cannotWriteToFile) })
        await full.open()
        #expect(full.state == .failed(DownloadProblem.diskFull.reason))
    }

    @Test func aFetchCanBeStopped() async {
        struct Slow: HTTPTransport {
            func send(_ request: URLRequest) async throws -> HTTPResponse {
                do { try await Task.sleep(for: .seconds(60)) } catch { throw URLError(.cancelled) }
                return HTTPResponse(status: 200, body: pdf)
            }
        }
        let file = opened(Slow()), work = Task { await file.open() }
        while file.state != .fetching(0) { await Task.yield() }
        work.cancel()
        await work.value
        #expect(file.state == .closed && leftovers == 0)
    }

    /// A download that can't be read makes room for the one Try Again brings.
    @Test func aBrokenOneIsTakenAwayAndFetchedAnew() async throws {
        let kept = store.fileURL(for: "b1", name: map.fileName)
        try FileManager.default.createDirectory(at: store.folder(for: "b1"), withIntermediateDirectories: true)
        try Data("<html>".utf8).write(to: kept)
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: pdf) }, file = opened(net)
        await file.open()
        #expect(file.state == .ready(kept) && net.requests.isEmpty)
        file.couldNotRead()
        guard case .failed(let reason) = file.state else { return #expect(Bool(false), "\(file.state)") }
        #expect(reason.contains("can't be read") && !FileManager.default.fileExists(atPath: kept.path(percentEncoded: false)))
        await file.open()
        #expect(net.requests.count == 1)
    }

    @Test func thePageIsRememberedForEachFile() {
        let places = PDFPlaces(store: store), other = BookFile(id: "78", name: "Tables.pdf", format: .pdf, size: 0)
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        #expect(places.page(of: map, in: "b1") == 0)
        places.left(map, in: "b1", at: 7)
        places.left(other, in: "b1", at: 2)
        let again = PDFPlaces(store: store)
        #expect(again.page(of: map, in: "b1") == 7 && again.page(of: other, in: "b1") == 2 && again.page(of: map, in: "b2") == 0)
        again.forgetAll()
        #expect(places.page(of: map, in: "b1") == 0)
    }
}
