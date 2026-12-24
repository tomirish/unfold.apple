import Foundation
import Testing
@testable import Unfold
@testable import UnfoldKit

/// The app's own sound over a real Audiobookshelf with made-up books. It runs only with
/// `TEST_RUNNER_UNFOLD_SERVER` and `TEST_RUNNER_UNFOLD_LISTENER_PASSWORD` set for xcodebuild.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["UNFOLD_SERVER"] != nil, "no practice server in the environment"))
struct PracticeServerAppTests {
    private struct World {
        let app: AppModel
        let player: Player
        let client: ABSClient
        let ids: [String: String]

        func truth(_ title: String) async throws -> MediaProgress? { try await client.progress()[ids[title]!] }
    }

    /// Signed in as the listener, with a book put at this place by the web app's own call.
    private func world(_ title: String, at place: Double) async throws -> World {
        let environment = ProcessInfo.processInfo.environment
        let credentials = try await ABSClient.signIn(to: try ServerAddress(parsing: environment["UNFOLD_SERVER"] ?? ""), username: "listener",
                                                     password: environment["UNFOLD_LISTENER_PASSWORD"] ?? "", transport: URLSessionTransport())
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(credentials), downloadStore: store)
        await app.start()
        let library = try #require(app.library), player = try #require(app.player), client = try #require(app.client)
        app.ahead?.stop()
        await library.load()
        let ids = Dictionary(uniqueKeysWithValues: library.books.map { ($0.title, $0.id) })
        // Never on a server with anyone's own books.
        try #require(ids.count == 7 && ids["Gap in the Middle"] != nil && ids["Three Rivers"] != nil)
        let id = try #require(ids[title])
        try await client.markUnfinished(id)
        for time in [place + 1, place] { _ = try await client.send("PATCH", "api/me/progress/\(id)", body: ["currentTime": time]) }
        return World(app: app, player: player, client: client, ids: ids)
    }

    private func becomesTrue(within seconds: Int, _ check: () -> Bool) async -> Bool {
        for _ in 0..<(seconds * 10) {
            if check() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return check()
    }

    @Test func theSoundGoesOnFromOneFileToTheNext() async throws {
        let world = try await world("Three Rivers", at: 112)
        await world.player.play(world.ids["Three Rivers"]!)
        #expect(world.player.elapsed == 112)
        #expect(await becomesTrue(within: 40) { world.player.elapsed > 124 })
        #expect(world.player.isPlaying && world.player.failure == nil && world.player.chapterIndex == 1)
        await world.player.pause()
        let there = try await world.truth("Three Rivers")?.currentTime
        #expect(there == world.player.elapsed)
        await world.app.signOut()
    }

    /// The 40-hour book, held on its way and let go on: every byte is there in the end.
    @Test func aLongDownloadIsHeldAndGoesOn() async throws {
        let world = try await world("The Long Night Almanac", at: 0)
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let downloader = BackgroundDownloader(store: store, name: "Unfold tests \(UUID().uuidString)")
        let downloads = DownloadsModel(store: store, fetcher: downloader)
        downloader.model = downloads
        let id = world.ids["The Long Night Almanac"]!
        func fraction() -> Double { if case .downloading(let part) = downloads.state(of: id) { part } else { -1 } }
        let book = try await world.client.book(id)
        await downloads.download(book, client: world.client)
        #expect(await becomesTrue(within: 60) { fraction() > 0.05 })
        await downloads.pause(id)
        try await Task.sleep(for: .seconds(1))
        let held = fraction()
        #expect(downloads.isPaused(id) && held > 0 && held < 1, "\(held)")
        try await Task.sleep(for: .seconds(3))
        #expect(fraction() == held)
        await downloads.goOn(id)
        #expect(await becomesTrue(within: 120) { downloads.isDownloaded(id) })
        let kept = try #require(store.book(id))
        #expect(store.size(of: kept) == 444_192_486)
        downloads.delete(id)
        await world.app.signOut()
    }

    /// The server has lost the second of its three files. AVFoundation finds that out in the middle of
    /// playing: the place must be the end of the first file, and no further.
    @Test func whereAFileIsGoneTheBookStopsAndSaysSo() async throws {
        let world = try await world("Gap in the Middle", at: 112)
        await world.player.play(world.ids["Gap in the Middle"]!)
        #expect(await becomesTrue(within: 60) { world.player.failure != nil })
        #expect(!world.player.isPlaying)
        let place = world.player.elapsed
        #expect(place > 118 && place < 121, "\(place)")
        await world.player.stop()
        #expect(try await world.truth("Gap in the Middle")?.currentTime == place)
        await world.app.signOut()
    }
}
