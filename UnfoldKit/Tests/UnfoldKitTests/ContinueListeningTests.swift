import Foundation
import Testing
@testable import UnfoldKit

@MainActor
struct ContinueListeningTests {
    let clock = TestClock()
    let server: FakeServer
    let phone: Phone
    let library: LibraryModel
    private var api: FakeConnection { FakeConnection(server: server, user: "u1") }
    private var row: [String] { library.continueListening.map(\.id) }

    init() async {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        server.set(1000, in: "book")
        phone = Phone(server, clock)
        let library = LibraryModel(api: Shelf(server: server), defaults: UserDefaults(suiteName: "unfold-row-\(UUID().uuidString)")!)
        self.library = library
        let store = phone.store
        library.onProgress = { store.noteServerPlaces($0, for: "u1") }
        library.placeHere = { store.place(of: $0) }
        phone.player.onPlace = { library.note($0) }
        await library.load()
    }

    /// For a row that opens a book's page: one of another library may well be there.
    @Test func onlyABookKnownToBeGoneIsGone() {
        func book(_ id: String, in place: String?) -> DayBook { DayBook(id: id, title: "", isPodcast: false, seconds: 1, libraryID: place) }
        let here = library.current?.id
        #expect(here != nil && library.mayHave(book("book", in: here)) && library.mayHave(book("book", in: nil)))
        #expect(!library.mayHave(book("gone", in: here)) && !library.mayHave(book("gone", in: nil)))
        #expect(library.mayHave(book("other", in: "another library")))
        let unread = LibraryModel(api: Shelf(server: server), defaults: UserDefaults(suiteName: "unfold-row-\(UUID().uuidString)")!)
        #expect(unread.mayHave(book("gone", in: here)))
    }

    @Test func aBookGoesAndKeepsItsPlace() async {
        #expect(row == ["book"])
        #expect(await library.remove("book", player: phone.player, api: api) == nil)
        #expect(row.isEmpty && server.time(in: "book") == 1000 && server.row("book")?.isHidden == true)
        await library.load()
        #expect(row.isEmpty && library.progress["book"]?.currentTime == 1000)
    }

    @Test func theBookInThePlayerIsClosedFirst() async {
        await phone.player.play("book")
        await phone.hear(7)
        #expect(await library.remove("book", player: phone.player, api: api) == nil)
        #expect(phone.player.session == nil && !phone.engine.playing && phone.player.finished == nil)
        #expect(server.time(in: "book") == 1007 && server.row("book")?.isHidden == true)
        await library.refreshPlaces()
        #expect(row.isEmpty)
    }

    @Test func playingItAgainBringsItBack() async {
        _ = await library.remove("book", player: phone.player, api: api)
        await phone.player.play("book")
        await phone.hear(15)
        #expect(row == ["book"])
        await library.refreshPlaces()
        #expect(row == ["book"])
    }

    @Test func playingItElsewhereBringsItBackToo() async {
        _ = await library.remove("book", player: phone.player, api: api)
        await library.refreshPlaces()
        server.set(2000, in: "book")
        await library.refreshPlaces()
        #expect(row == ["book"])
    }

    @Test func withNoConnectionItSaysSoAndStays() async {
        server.signal = false
        #expect(await library.remove("book", player: phone.player, api: api) == .offline)
        #expect(row == ["book"])
    }

    /// A load that was under way when the book was taken off.
    @Test func anOlderAnswerDoesNotBringItBack() async {
        library.hide("book")
        await library.refreshPlaces()
        #expect(row.isEmpty)
    }
}
