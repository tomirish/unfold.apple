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

/// Up Next in the car. CarPlay itself is not here: these are the tabs and rows given to it.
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
        car.upNextTab.sections.flatMap(\.items).compactMap { ($0 as? CPListItem)?.text }
    }

    @Test func theCarHasRoomForFourTabs() {
        let car = CarPlaySceneDelegate()
        #expect(car.tabs(most: 5).map(\.title) == ["Continue", "Up Next", "Library", "Downloaded"])
        #expect(car.tabs(most: 4).count == 4)
        #expect(car.tabs(most: 3).map(\.title) == ["Continue", "Up Next", "Downloaded"])
        #expect(car.tabs(most: 2).count == 2)
        #expect(car.tabs(most: CPTabBarTemplate.maximumTabCount).count <= CPTabBarTemplate.maximumTabCount)
        print("CARTABS \(CPTabBarTemplate.maximumTabCount)")
    }

    @Test func theQueueIsThereInItsOrderAndFollowsThePhone() async throws {
        let app = seriesApp(server), car = await car(app)
        #expect(await wait { titles(car) == ["Book n2", "Book n3", "Book n4"] }, "\(titles(car))")
        #expect(car.upNextTab.sections.map(\.header) == ["North"])
        // Added on the phone, with nobody touching the car.
        await app.upNext?.add(["alone"])
        #expect(await wait { titles(car).first == "Book alone" }, "\(titles(car))")
        #expect(car.upNextTab.sections.map(\.header) == ["Your Picks", "North"])
    }

    @Test func aTapPlaysTheBookAndItLeavesTheList() async throws {
        let app = seriesApp(server), car = await car(app)
        #expect(await wait { titles(car).count == 3 })
        let item = try #require(car.upNextTab.sections.first?.items.first as? CPListItem)
        await withCheckedContinuation { done in item.handler?(item) { done.resume() } }
        #expect(app.player?.session?.libraryItemId == "n2" && app.player?.isPlaying == true)
        #expect(await wait { titles(car) == ["Book n3", "Book n4"] }, "\(titles(car))")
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
        let items = car.upNextTab.sections.flatMap(\.items).compactMap { $0 as? CPListItem }
        #expect(items.map(\.detailText) == ["Needs a connection", "Ben Example · 10 h 0 min", "Needs a connection"])
        await withCheckedContinuation { done in items[1].handler?(items[1]) { done.resume() } }
        #expect(app.player?.session?.libraryItemId == "n3" && app.player?.isPlaying == true)
        await app.player?.stop()
    }

    @Test func anEmptyListSaysWhatToDo() async {
        let app = seriesApp(server)
        await app.start()
        app.upNext?.continuesSeries = false
        defer { app.upNext?.continuesSeries = true }
        let car = await car(app)
        #expect(titles(car).isEmpty && car.upNextTab.emptyViewTitleVariants == ["Nothing Up Next"])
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
