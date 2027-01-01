import Foundation
import Testing
@testable import UnfoldKit

private func opened(_ book: MadeUpEbook) throws -> Ebook { try opened(book.data) }

private func opened(_ data: Data) throws -> Ebook {
    let url = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString).epub")
    try data.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    return try Ebook(url: url)
}

private let three = MadeUpEbook(chapters: [.init(file: "text/one.xhtml", title: "One", body: "<p>First</p>"),
                                           .init(file: "text/two words.xhtml", title: "Two", body: "<p>Second</p>"),
                                           .init(file: "three.xhtml", title: "Three", body: "<p>Third</p>")])

struct EbookTests {
    @Test(arguments: [false, true]) func itHasItsChaptersAndItsContents(isOld: Bool) throws {
        var made = three
        made.isOld = isOld
        // A name with a space stands in a link in another way.
        made.chapters[1].file = "text/two%20words.xhtml"
        var zip = made.zip
        for index in zip.entries.indices { zip.entries[index].name = zip.entries[index].name.replacing("%20", with: " ") }
        let book = try opened(zip.data)
        #expect(book.chapters.map(\.path) == ["OEBPS/text/one.xhtml", "OEBPS/text/two words.xhtml", "OEBPS/three.xhtml"])
        #expect(book.contents.map(\.title) == ["One", "Two", "Three"] && book.contents.map(\.chapter) == [0, 1, 2])
        #expect(book.chapter(at: "OEBPS/three.xhtml") == 2)
    }

    @Test func theContentsHaveLevelsAndMarks() throws {
        var made = three
        made.contents = """
        <ol><li><span>Part of no page</span><ol><li><a href="text/one.xhtml">The <b>First</b>
          One</a><ol><li><a href="text/one.xhtml#b">Within</a></li></ol></li></ol></li>
        <li><a href="three.xhtml">Three</a></li><li><a href="https://www.example.com/">Outside</a></li><li><a href="gone.xhtml">Gone</a></li></ol>
        """
        let lines = try opened(made).contents
        #expect(lines.map(\.title) == ["The First One", "Within", "Three"])
        #expect(lines.map(\.level) == [0, 1, 0] && lines.map(\.mark) == [nil, "b", nil] && lines.map(\.chapter) == [0, 0, 2])
    }

    @Test func howFarTheBookIs() throws {
        let book = try opened(three)
        #expect(book.part(chapter: 0, 0) == 0 && book.part(chapter: 2, 1) == 1 && book.part(chapter: 9, 1) == 0)
        #expect(book.part(chapter: 0, 1) == book.part(chapter: 1, 0) && book.part(chapter: 1, 0.5) > book.part(chapter: 1, 0.2))
    }

    @Test func itsFilesComeWithTheirTypes() throws {
        var made = three
        made.files = ["style.css": Data("p{}".utf8), "code.js": Data("alert(1)".utf8), "odd.bin": Data([1])]
        let book = try opened(made)
        #expect(book.file("OEBPS/style.css")?.type == "text/css" && book.file("OEBPS/three.xhtml")?.type == "application/xhtml+xml")
        // No page needs a script, nor what nobody knows.
        #expect(book.file("OEBPS/code.js") == nil && book.file("OEBPS/odd.bin") == nil && book.file("OEBPS/gone.css") == nil)
        #expect(book.file("../three.xhtml") == nil && book.file("META-INF/container.xml") == nil)
    }

    /// As XML the page would end at the mistake.
    @Test func aPageWithAMistakeIsServedAsHTML() throws {
        var made = three
        made.chapters[0].body = "<p>First &nbsp;<br>and <a id=\"x\"/>more"
        made.chapters[0].head = "<title/>"
        let file = try #require(try opened(made).file("OEBPS/text/one.xhtml")), text = String(decoding: file.data, as: UTF8.self)
        #expect(file.type.hasPrefix("text/html") && text.contains("<title></title>") && text.contains("<a id=\"x\"></a>more") && text.contains("<br>"))
    }

    // MARK: What can't be shown

    private func problem(_ book: MadeUpEbook) -> Ebook.Problem? { problem(book.data) }
    private func problem(_ data: Data) -> Ebook.Problem? {
        do { _ = try opened(data) } catch { return error as? Ebook.Problem }
        return nil
    }

    @Test func aProtectedBookSaysSo() {
        func encrypted(_ algorithm: String) -> Data {
            Data(#"<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#"><enc:EncryptedData><enc:EncryptionMethod Algorithm="\#(algorithm)"/><enc:CipherData><enc:CipherReference URI="OEBPS/three.xhtml"/></enc:CipherData></enc:EncryptedData></encryption>"#.utf8)
        }
        var made = three
        for (name, data, expected) in [("META-INF/encryption.xml", encrypted("http://www.w3.org/2001/04/xmlenc#aes128-cbc"), Ebook.Problem.protected),
                                       ("META-INF/encryption.xml", Data("<broken".utf8), .protected),
                                       ("META-INF/license.lcpl", Data("{}".utf8), .protected), ("META-INF/sinf.xml", Data("<a/>".utf8), .protected),
                                       ("META-INF/encryption.xml", encrypted("http://www.idpf.org/2008/embedding"), nil)] as [(String, Data, Ebook.Problem?)] {
            made.extra = [name: data]
            #expect(problem(made) == expected, "\(name)")
        }
        #expect(Ebook.Problem.protected.reason.contains("copy-protected"))
    }

    @Test func whatIsNoBookIsDamaged() {
        #expect(problem(Data("<html>".utf8)) == .damaged && problem(Data()) == .damaged)
        #expect(problem(MadeUpZip(entries: [.init(name: "a", data: Data("b".utf8))]).data) == .damaged)
        #expect(problem(MadeUpEbook(chapters: [])) == .damaged)
        var fixed = three
        fixed.metadata = #"<meta property="rendition:layout">pre-paginated</meta>"#
        #expect(problem(fixed) == .fixedLayout)
    }

    /// The package file names what lies outside: there is no such file, and the book opens without it.
    @Test func aLinkOutOfTheBookIsNone() throws {
        #expect(EbookPath("../../etc/hosts", from: "OEBPS/a.xhtml") == nil && EbookPath("%2e%2e/%2e%2e/etc/hosts", from: "OEBPS/a.xhtml") == nil)
        #expect(EbookPath("/etc/hosts", from: "a") == nil && EbookPath("file:///etc/hosts", from: "a") == nil && EbookPath("https://www.example.com", from: "a") == nil)
        #expect(EbookPath("../b.xhtml#x%20y", from: "OEBPS/text/a.xhtml") == EbookPath("b.xhtml#x%20y", from: "OEBPS/a.xhtml"))
        #expect(EbookPath("#x", from: "a/b")?.file == "a/b" && EbookPath("#x", from: "a/b")?.mark == "x")
        var made = three
        made.chapters.append(.init(file: "../../../secret.xhtml", title: "Secret", body: ""))
        #expect(try opened(made).chapters.count == 3)
    }

    /// It would grow to gigabytes, or fetch a file of the device's.
    @Test func entitiesAreRefused() {
        let laughs = (1...9).map { #"<!ENTITY l\#($0) "\#(String(repeating: "&l\($0 - 1);", count: 10))">"# }.joined()
        for text in [#"<!DOCTYPE a [<!ENTITY l0 "ha">\#(laughs)]><a>&l9;</a>"#, #"<!DOCTYPE a [<!ENTITY x SYSTEM "file:///etc/hosts">]><a>&x;</a>"#] {
            #expect(EbookXML(Data(text.utf8)).root == nil && EbookXML(text.data(using: .utf16)!).root == nil)
        }
        #expect(EbookXML(Data(#"<!DOCTYPE a SYSTEM "http://127.0.0.1:9/a.dtd"><a>b</a>"#.utf8)).root?.text == "b")
        #expect(EbookXML(Data((String(repeating: "<a>", count: 5_000) + String(repeating: "</a>", count: 5_000)).utf8)).root == nil)
    }
}

struct EbookTextTests {
    private func text(_ body: String) -> EbookText { EbookText(page: Data(MadeUpEbook.page("Not <this>", body).utf8)) }
    private func words(_ body: String) -> String { String(decoding: text(body).letters, as: UTF16.self).trimmingCharacters(in: .whitespaces) }

    @Test func itHasTheWordsOfThePageAlone() {
        #expect(words("<h1>One</h1><p class='a>b'>Two\n  <b>th</b>ree</p><!-- <p>no</p> --><style>p{}</style><script>no()</script>four") == "One Two three four")
        #expect(words("a &lt; b &amp; c &#8212; &#x41;&eacute;&unknown; <![CDATA[<d>]]> 1 < 2") == "a < b & c \u{2014} A\u{E9}&unknown; <d> 1 < 2")
        #expect(words("so\u{AD}fa<svg><text>no</text></svg>bed") == "sofa bed")
        #expect(EbookText(page: Data()).letters.isEmpty && !EbookText(page: Data("no tags <p".utf8)).letters.isEmpty)
    }

    /// Spaces count for nothing, a picture for one, and a hidden hyphen too.
    @Test func placesAreCountedAsTheScriptDoes() {
        let all = text("<p>ab  c</p>\n<p><img src='x'/>d so\u{AD}f</p>")
        let letters = Dictionary(zip(all.letters, all.places)) { first, _ in first }
        #expect("abcdsof".utf16.map { letters[$0] } == [0, 1, 2, 4, 5, 6, 8])
    }

    private func found(_ wanted: String, in body: String) -> [EbookHit] { Ebook.hits(for: wanted, in: text(body), chapter: 3) }

    @Test func whatIsFoundHasItsPlaceAndWhatStandsAround() {
        let hits = found("gate", in: "<p>It ended at a Gate with no fence.</p><p>“A <i>ga</i>te?” said Ben.</p>")
        #expect(hits.map(\.words) == ["Gate", "gate"] && hits.map(\.length) == [4, 4] && hits.map(\.id) == [0, 1])
        #expect(hits[0].before == "It ended at a " && hits[0].after.hasPrefix(" with no fence."))
        #expect(hits[0].place == EbookPlace(chapter: 3, letter: 10) && hits[1].before.hasSuffix("“A "))
        #expect(found("zebra", in: "<p>gate</p>").isEmpty)
    }

    @Test func aSearchGoesThroughTheWholeBook() async throws {
        var made = three
        made.chapters[0].body = "<p>It’s a caf&eacute;</p>"
        let book = try opened(made)
        func all(_ words: String) async -> [EbookHit] { await book.hits(for: words).reduce(into: []) { $0 += $1 } }
        // Typed without what is printed.
        #expect(await all("it's  A cafe").map(\.place) == [EbookPlace(chapter: 0, letter: 0)])
        #expect(await all("i").map(\.place.chapter) == [0, 2])
        #expect(await all("  ").isEmpty)
        made.chapters[0].body = String(repeating: "e ", count: 1_000)
        #expect(await book.hits(for: "zzz").reduce(0) { $0 + $1.count } == 0)
        #expect(try await opened(made).hits(for: "e").reduce(0) { $0 + $1.count } == Ebook.mostHits)
    }

    @MainActor @Test func theSettingsAreKept() {
        let defaults = MemoryDefaults(), settings = EbookSettings(defaults: defaults)
        #expect(settings.points == 19 && settings.font == .serif && settings.pages == .automatic)
        settings.size = 6
        settings.font = .own
        settings.pages = .paper
        let again = EbookSettings(defaults: defaults)
        #expect(again.size == 6 && again.font == .own && again.pages == .paper)
        defaults.set(99, forKey: "ebookSize")
        #expect(EbookSettings(defaults: defaults).size == 3)
    }

    @Test func thePlaceIsKept() {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: store.root) }
        let places = EbookPlaces(store: store), file = BookFile(id: "5", name: "", format: .epub, size: 0)
        #expect(places.place(of: file, in: "b1") == nil)
        places.left(file, in: "b1", at: EbookPlace(chapter: 2, letter: 300))
        PDFPlaces(store: store).left(file, in: "b1", at: 4)
        #expect(places.place(of: file, in: "b1") == EbookPlace(chapter: 2, letter: 300) && places.place(of: file, in: "b2") == nil)
        places.forgetAll()
        #expect(places.place(of: file, in: "b1") == nil && PDFPlaces(store: store).page(of: file, in: "b1") == 4)
    }
}
