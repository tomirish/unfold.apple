import CarPlay
import Foundation
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

private func wait(until done: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if await done() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await done()
}

@MainActor
private func seriesApp(_ server: SeriesServer, _ store: DownloadStore? = nil) -> AppModel {
    let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)")
    return AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: store ?? DownloadStore(root: folder)) { SilentEngine() }
}

/// The car's tabs and what they open. CarPlay itself is not here: these are the tabs and rows given to it.
@MainActor
@Suite(.serialized)
struct CarUpNextTests {
    private let server = SeriesServer()

    private func car(_ app: AppModel) async -> CarPlaySceneDelegate {
        let car = CarPlaySceneDelegate()
        car.app = app
        await car.fillLists()
        return car
    }

    private func titles(_ car: CarPlaySceneDelegate) -> [String] {
        rows(car.continueTab).dropFirst().compactMap(\.text)
    }

    private func rows(_ list: CPListTemplate?) -> [CPListItem] { (list?.sections ?? []).flatMap(\.items).compactMap { $0 as? CPListItem } }

    private func tap(_ item: CPListItem) async { await withCheckedContinuation { done in item.handler?(item) { done.resume() } } }

    private func tiles(_ car: CarPlaySceneDelegate) -> CPListImageRowItem? { car.libraryTab.sections.first?.items.first as? CPListImageRowItem }

    private func names(_ car: CarPlaySceneDelegate) -> [String] {
        (tiles(car)?.elements ?? []).compactMap { ($0 as? CPListImageRowItemCondensedElement)?.title }
    }

    @Test func theCarHasThreeTabs() {
        let car = CarPlaySceneDelegate()
        #expect(car.tabs(most: 5).map(\.title) == ["Continue", "New", "Library"])
        #expect(car.tabs(most: 3).count == 3)
        #expect(car.tabs(most: 2).map(\.title) == ["Continue", "Library"])
        #expect(car.tabs(most: 1).count == 1)
        #expect(car.tabs(most: CPTabBarTemplate.maximumTabCount).count <= CPTabBarTemplate.maximumTabCount)
        print("CARTABS \(CPTabBarTemplate.maximumTabCount)")
    }

    @Test func theQueueIsThereInItsOrderAndFollowsThePhone() async throws {
        let app = seriesApp(server), car = await car(app)
        #expect(await wait { titles(car) == ["Book n2", "Book n3", "Book n4"] }, "\(titles(car))")
        #expect(car.continueTab.sections.map(\.header) == [nil, "Up Next"])
        #expect(rows(car.continueTab).first?.text == "Book n1" && rows(car.continueTab).first?.detailText == hard("8 h 37 min left"))
        // Added on the phone, with nobody touching the car.
        await app.upNext?.add(["alone"])
        #expect(await wait { titles(car).first == "Book alone" }, "\(titles(car))")
    }

    @Test func aTapPlaysTheBookAndItLeavesTheList() async throws {
        let app = seriesApp(server), car = await car(app)
        #expect(await wait { titles(car).count == 3 })
        await tap(rows(car.continueTab)[1])
        #expect(app.player?.session?.libraryItemId == "n2" && app.player?.isPlaying == true)
        #expect(await wait { titles(car) == ["Book n3", "Book n4"] }, "\(titles(car))")
        #expect(rows(car.continueTab).first?.text == "Book n2" && rows(car.continueTab).first?.isPlaying == true)
        await app.player?.stop()
    }

    /// The time goes on in the row, and the list is not made again under the driver's finger.
    @Test func theTimeGoesOnInItsRow() async throws {
        let app = seriesApp(server), car = await car(app)
        #expect(await wait { titles(car).count == 3 })
        let row = try #require(rows(car.continueTab).first)
        app.library?.note(MediaProgress(libraryItemId: "n1", currentTime: 8600, duration: 36_000, isFinished: false))
        #expect(await wait { row.detailText == hard("7 h 37 min left") })
        #expect(rows(car.continueTab).first === row)
    }

    @Test func newIsThePhonesList() async throws {
        let app = seriesApp(server), car = await car(app)
        #expect(await wait { rows(car.newTab).count == 5 })
        #expect(rows(car.newTab).map(\.text) == app.browse?.newest.map(\.title))
    }

    /// All books, then the lists the phone shows. A series opens its books, and a tap there plays one.
    @Test func aTileOpensItsListAndASeriesItsBooks() async throws {
        let defaults = UserDefaults(suiteName: "unfold-car-\(UUID().uuidString)")!
        var layout = ListLayout()
        layout[.authors] = false
        layout[.narrators] = true
        layout.keep(in: defaults)
        let app = seriesApp(server), car = CarPlaySceneDelegate()
        car.app = app
        car.defaults = defaults
        var opened: [CPListTemplate] = []
        car.open = { opened.append($0) }
        await car.fillLists()
        await app.browse?.settled()
        #expect(names(car) == ["All Books", "Series", "Downloads", "Narrators"])
        let item = try #require(tiles(car))
        await withCheckedContinuation { done in item.listImageRowHandler?(item, 0) { done.resume() } }
        #expect(opened.last?.title == "All Books" && rows(opened.last).count == 5)
        await withCheckedContinuation { done in item.listImageRowHandler?(item, 1) { done.resume() } }
        #expect(opened.last?.title == "Series" && rows(opened.last).map(\.text) == ["North"] && rows(opened.last).first?.detailText == "4 books")
        await tap(try #require(rows(opened.last).first))
        #expect(opened.last?.title == "North" && rows(opened.last).map(\.text) == ["Book n1", "Book n2", "Book n3", "Book n4"])
        #expect(rows(opened.last).last?.detailText == "Book 4")
        await tap(rows(opened.last)[2])
        #expect(app.player?.session?.libraryItemId == "n3" && opened.count == 3)
        await app.player?.stop()
    }

    /// In a tunnel, with Unfold opened by the car: the list was kept, and a downloaded book plays.
    @Test func withNoConnectionTheDownloadedBookPlays() async throws {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let before = seriesApp(server, store)
        await before.start()
        await before.library?.load()
        #expect(await wait { before.upNext?.books.count == 3 })
        let file = DownloadedBook.File(track: AudioTrack(index: 1, duration: 36_000), name: "track-1.mp3")
        try store.save(DownloadedBook(id: "n3", title: "Book n3", author: "Ben Example", duration: 36_000, chapters: [], files: [file], downloadedAt: Date()))
        try Data([0]).write(to: store.fileURL(for: "n3", name: file.name))
        server.loseSignal()

        let app = seriesApp(server, store), car = await car(app)
        #expect(await wait { titles(car) == ["Book n2", "Book n3", "Book n4"] }, "\(titles(car))")
        let items = Array(rows(car.continueTab).dropFirst())
        #expect(items.map(\.detailText) == ["Needs a connection", hard("Ben Example · 10 h"), "Needs a connection"])
        // The book heard before the tunnel, with its place. New and Library have what is on the phone.
        #expect(rows(car.continueTab).first?.text == "Book n1")
        #expect(await wait { rows(car.newTab).map(\.text) == ["Book n3"] && rows(car.libraryTab).map(\.text) == ["Book n3"] }, "\(rows(car.newTab).map(\.text)) \(rows(car.libraryTab).map(\.text))")
        #expect(car.libraryTab.sections.map(\.header) == ["Downloads"])
        await tap(items[1])
        #expect(app.player?.session?.libraryItemId == "n3" && app.player?.isPlaying == true)
        await app.player?.stop()
    }

    /// The signal goes with the car's lists on the screen: an open one closes, and the tabs have what plays, until it is back.
    @Test func aLostConnectionLeavesWhatIsDownloaded() async throws {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        await seriesApp(server, store).start()
        let file = DownloadedBook.File(track: AudioTrack(index: 1, duration: 36_000), name: "track-1.mp3")
        try store.save(DownloadedBook(id: "n3", title: "Book n3", author: "Ben Example", duration: 36_000, chapters: [], files: [file], downloadedAt: Date()))
        try Data([0]).write(to: store.fileURL(for: "n3", name: file.name))
        let app = seriesApp(server, store), car = await car(app)
        var closed = 0
        car.closeLists = { closed += 1 }
        #expect(await wait { tiles(car) != nil } && closed == 0)
        server.loseSignal()
        await app.serverMayBeGone()
        #expect(await wait { rows(car.libraryTab).map(\.text) == ["Book n3"] && rows(car.newTab).map(\.text) == ["Book n3"] })
        await app.serverMayBeGone()
        #expect(closed == 1)
        // A list that lay under the player, or under a message, and is there again.
        car.templateDidAppear(CPListTemplate(title: "All Books", sections: []), animated: true)
        #expect(closed == 2)
        server.loseSignal(false)
        await app.serverMayBeBack()
        #expect(await wait { tiles(car) != nil } && closed == 2)
        car.templateDidAppear(CPListTemplate(title: "All Books", sections: []), animated: true)
        #expect(closed == 2)
    }

    /// From Wi-Fi to cellular, with a server that answers a moment later than the network is there: the lists stay. Only a gap that lasts is a loss.
    @Test func aShortGapIsNoLoss() async throws {
        let app = seriesApp(server), car = await car(app)
        #expect(await wait { tiles(car) != nil })
        server.loseSignal()
        async let gap: Void = app.networkChanged(isThere: false)
        try await Task.sleep(for: .milliseconds(100))
        await app.networkChanged(isThere: true)
        await gap
        try await Task.sleep(for: .seconds(3.5))
        #expect(app.library?.error == nil && tiles(car) != nil)
        await app.networkChanged(isThere: false)
        #expect(app.library?.error == nil)
        #expect(await wait { app.library?.error == .offline && tiles(car) == nil })
    }

    /// Opened by the car with no signal and no window on the phone: a downloaded book outside any series that was begun.
    @Test func withNoConnectionABegunDownloadIsThereToGoOnWith() async throws {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        await seriesApp(server, store).start()
        let owner = try #require(store.owner)
        let file = DownloadedBook.File(track: AudioTrack(index: 1, duration: 36_000), name: "track-1.mp3")
        try store.save(DownloadedBook(id: "alone", title: "Book alone", author: "Ben Example", duration: 36_000, chapters: [], files: [file], downloadedAt: Date()))
        try Data([0]).write(to: store.fileURL(for: "alone", name: file.name))
        store.noteServerPlaces(["alone": MediaProgress(libraryItemId: "alone", currentTime: 5000, duration: 36_000, isFinished: false, lastUpdate: 1)], for: owner)
        server.loseSignal()
        let app = seriesApp(server, store), car = await car(app)
        #expect(await wait { rows(car.continueTab).map(\.text) == ["Book alone"] }, "\(rows(car.continueTab).map(\.text))")
        #expect(rows(car.continueTab).first?.detailText == hard("8 h 37 min left"))
    }

    /// Two books in progress. The one taken off Continue Listening leaves the car, and what is up next follows the other.
    @Test func theBookAndWhatIsUpNextBelongTogether() async throws {
        let app = seriesApp(server), car = await car(app)
        let library = try #require(app.library), player = try #require(app.player), client = try #require(app.client)
        library.note(MediaProgress(libraryItemId: "n1", currentTime: 5000, duration: 36_000, isFinished: false, lastUpdate: 1))
        library.note(MediaProgress(libraryItemId: "alone", currentTime: 5000, duration: 36_000, isFinished: false, lastUpdate: 2))
        await app.upNext?.refresh()
        #expect(await wait { rows(car.continueTab).first?.text == "Book alone" })
        _ = await library.removeFromContinueListening("alone", player: player, client: client)
        #expect(await wait { rows(car.continueTab).map(\.text) == ["Book n1", "Book n2", "Book n3", "Book n4"] }, "\(rows(car.continueTab).map(\.text))")
        // The last one heard was finished: its series goes on, and not under another book.
        library.note(MediaProgress(libraryItemId: "alone", currentTime: 5000, duration: 36_000, isFinished: false, lastUpdate: 3))
        library.note(MediaProgress(libraryItemId: "n1", currentTime: 36_000, duration: 36_000, isFinished: true, lastUpdate: 4))
        await app.upNext?.refresh()
        #expect(await wait { rows(car.continueTab).map(\.text) == ["Book n2", "Book n3", "Book n4"] }, "\(rows(car.continueTab).map(\.text))")
        #expect(car.continueTab.sections.map(\.header) == ["Up Next"])
    }

    @Test func withNothingUpNextThereIsOnlyTheBook() async {
        let app = seriesApp(server)
        await app.start()
        app.upNext?.continuesSeries = false
        defer { app.upNext?.continuesSeries = true }
        let car = await car(app)
        #expect(car.continueTab.sections.map(\.header) == [nil] && rows(car.continueTab).map(\.text) == ["Book n1"])
    }
}

/// The large widget's file: the book, and the three after it.
@MainActor
@Suite(.serialized)
struct NextOnTheWidgetTests {
    private let server = SeriesServer()
    private let folder = WidgetFolder(root: FileManager.default.temporaryDirectory.appending(path: "Widget \(UUID().uuidString)"))

    @Test func theNextBooksFollowTheQueue() async throws {
        let app = seriesApp(server), bridge = WidgetBridge(app: app, folder: folder, reload: {})
        bridge.follow()
        await app.start()
        await app.library?.load()
        func next() -> [String]? { folder.read()?.book?.next?.map(\.id) }
        #expect(await wait { folder.read()?.book?.id == "n1" && next() == ["n2", "n3", "n4"] })
        // A fourth is not written.
        await app.upNext?.add(["alone"])
        #expect(await wait { next() == ["alone", "n2", "n3"] })
        // One of them plays: it is the book on top, and not in the list any more.
        await app.player?.play("n2")
        #expect(await wait { folder.read()?.book?.id == "n2" && next() == ["alone", "n3", "n4"] }, "\(String(describing: next()))")
        await app.player?.stop()
    }

    @Test func withNoConnectionTheyStay() async throws {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let before = seriesApp(server, store)
        await before.start()
        await before.library?.load()
        #expect(await wait { before.upNext?.books.count == 3 })
        WidgetBridge(app: before, folder: folder, reload: {}).update()
        server.loseSignal()
        let app = seriesApp(server, store), bridge = WidgetBridge(app: app, folder: folder, reload: {})
        await bridge.play("n1")
        #expect(folder.read()?.book?.failure == "No connection" && folder.read()?.book?.next?.map(\.id) == ["n2", "n3", "n4"])
    }

    @Test func fourCoversAreFetched() async throws {
        struct Covers: HTTPTransport {
            let server: SeriesServer, picture: Data
            func send(_ request: URLRequest) async throws -> HTTPResponse {
                request.url?.path().hasSuffix("/cover") == true ? HTTPResponse(status: 200, body: picture) : try await server.send(request)
            }
        }
        CoverStore.shared.empty()
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 60)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 60, height: 60)) }
        let app = AppModel(store: InMemorySecretStore(person()), transport: Covers(server: server, picture: picture),
                           downloadStore: DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))) { SilentEngine() }
        final class Words { var count = 0 }
        let words = Words(), bridge = WidgetBridge(app: app, folder: folder, reload: { words.count += 1 })
        bridge.follow()
        await app.start()
        await app.library?.load()
        #expect(await wait { ["n1", "n2", "n3", "n4"].allSatisfy { folder.cover(for: $0) != nil } })
        // Not one for each cover: the system counts how often widgets are drawn again.
        #expect(words.count < 10, "\(words.count)")
    }
}
