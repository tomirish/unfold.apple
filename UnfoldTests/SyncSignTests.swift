import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// The sign on top of Home, and its sheet.
@MainActor
@Suite(.serialized)
struct SyncSignTests {
    private let server = SmallServer()

    private struct Shown {
        let app: AppModel
        let player: Player
        let library: LibraryModel
        let sync: SyncModel
        let window: UIWindow
    }

    /// Signed in with the library loaded, and then this is heard with the server away.
    private func start(unsent: [(book: String, title: String, seconds: Double, refusals: Int)] = []) async throws -> AppModel {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: store) { SilentEngine() }
        await app.start()
        await app.library?.load()
        guard !unsent.isEmpty else { return app }
        server.loseSignal()
        await app.library?.load()
        for (i, one) in unsent.enumerated() {
            var record = ListeningRecord(session: LocalSession(libraryItemId: one.book, displayTitle: one.title, displayAuthor: "", duration: 36_000,
                                                               startTime: 0, now: Date(timeIntervalSinceNow: -60 * Double(i + 1))))
            record.unsent = one.seconds
            record.session.timeListening = one.seconds
            record.refusals = one.refusals
            record.refusedAt = Date().timeIntervalSince1970 * 1000
            try store.listening.save(record)
        }
        await app.sync?.refresh()
        return app
    }

    private func show(_ app: AppModel, _ page: (LibraryModel, Player, ABSClient) -> some View) throws -> Shown {
        let library = try #require(app.library), player = try #require(app.player), client = try #require(app.client)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: page(library, player, client)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        return Shown(app: app, player: player, library: library, sync: try #require(app.sync), window: window)
    }

    private func home(_ app: AppModel) throws -> Shown {
        try show(app) { HomeView(library: $0, player: $1, client: $2, path: .constant([])) {}.environment(Navigation()) }
    }

    private func status(_ shown: Shown) -> SyncStatus { SyncStatus(app: shown.app, sync: shown.sync, library: shown.library) }

    @Test func homeSaysHowMuchWaitsAndThenNothing() async throws {
        let shown = try home(try await start(unsent: [("b1", "Three Parts", 1080, 0), ("b1", "Three Parts", 420, 0)]))
        defer { shown.window.isHidden = true }
        #expect(try await becomes { status(shown).state == .waiting })
        #expect(status(shown).word == "25 min" && shown.sync.waiting.map(\.title) == ["Three Parts"])
        #expect(status(shown).spoken.hasPrefix("25 minutes still to send to your server"))
        try await expect(shown.window, says: ["Home", "25 min"], not: ["Check your connection"])
        server.loseSignal(false)
        await shown.app.trySyncAgain()
        #expect(try await becomes { status(shown).state == .allThere })
        #expect(shown.library.error == nil)
    }

    /// With the library still on screen, no box says it a second time.
    @Test func withNothingWaitingItSaysNoServer() async throws {
        let shown = try home(try await start())
        defer { shown.window.isHidden = true }
        #expect(try await becomes { status(shown).state == .allThere && shown.sync.lastSynced != nil })
        #expect(status(shown).word == nil)
        server.loseSignal()
        await shown.library.load()
        try await expect(shown.window, says: ["No Server", "Continue Listening"], not: ["Check your connection", "Try Again"])
        server.loseSignal(false)
        await shown.library.load()
        try await expect(shown.window, says: ["Continue Listening"], not: ["No Server"])
    }

    @Test func aRefusedSignInKeepsItsBox() async throws {
        let shown = try home(try await start())
        defer { shown.window.isHidden = true }
        server.refuseSignIn()
        await shown.library.load()
        #expect(try await becomes { shown.app.signInNeeded })
        shown.app.isAskingToSignIn = false
        try await expect(shown.window, says: ["sign in again", "Sign In"], not: ["No Server"])
    }

    @Test func theSheetNamesTheBooks() async throws {
        let app = try await start(unsent: [("b1", "Three Parts", 1080, 0), ("b2", "Another Book", 420, 0), ("b3", "A Lost Book", 60, 3)])
        let sync = try #require(app.sync)
        let shown = try show(app) { SyncSheet(sync: sync, library: $0, client: $2) }
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["25 min still to send", "Three Parts", "18 min", "Another Book", "7 min", "A Lost Book", "Try Again"])
    }

    @Test func withNothingWaitingThereIsNothingToPress() async throws {
        let app = try await start()
        let sync = try #require(app.sync)
        #expect(try await becomes { sync.lastSynced != nil })
        let shown = try show(app) { SyncSheet(sync: sync, library: $0, client: $2) }
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["All on your server", "Last synced", "Today"], not: ["Try Again"])
    }

    @Test func eachStateHasAShapeAndASentenceOfItsOwn() {
        let all = SyncModel.State.allCases.map { SyncStatus(state: $0, waiting: 1500, refused: 1, isSignInNeeded: false) }
        #expect(Set(all.map(\.symbol)).count == all.count && Set(all.map(\.spoken)).count == all.count)
        for one in all { #expect(UIImage(systemName: one.symbol) != nil) }
    }
}
