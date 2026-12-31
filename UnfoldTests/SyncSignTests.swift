import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// The sign on top of the Library, the row in Settings, and their sheet.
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

    private func page(_ app: AppModel) throws -> Shown {
        try show(app) { LibraryView(library: $0, browse: app.browse!, player: $1, client: $2, navigation: Navigation(), isWide: false) {} }
    }

    private func status(_ shown: Shown) -> SyncStatus { SyncStatus(app: shown.app, sync: shown.sync, library: shown.library) }

    @Test func thePageSaysOfflineAndThenNothing() async throws {
        let shown = try page(try await start(unsent: [("b1", "Three Parts", 1080, 0), ("b1", "Three Parts", 420, 0)]))
        defer { shown.window.isHidden = true }
        #expect(try await becomes { status(shown).state == .waiting })
        #expect(status(shown).sign == .offline && status(shown).line(for: .offline) == hard("Offline · 25 min") && shown.sync.waiting.map(\.title) == ["Three Parts"])
        #expect(status(shown).spoken.hasPrefix("25 minutes still to send to your server"))
        try await expect(shown.window, says: ["Audiobooks", "Offline"], not: ["25 min", "Check your connection"])
        server.loseSignal(false)
        await shown.app.trySyncAgain()
        #expect(try await becomes { status(shown).state == .allThere })
        #expect(shown.library.error == nil)
        try await expect(shown.window, says: ["Audiobooks"], not: ["Offline", "Syncing", "All on your server"])
    }

    /// With the library still on screen, no box says it a second time.
    @Test func withNothingWaitingItSaysOfflineToo() async throws {
        let shown = try page(try await start())
        defer { shown.window.isHidden = true }
        #expect(try await becomes { status(shown).state == .allThere && shown.sync.lastSynced != nil })
        server.loseSignal()
        await shown.library.load()
        try await expect(shown.window, says: ["Offline", "Resume"], not: ["Check your connection", "Try Again"])
        server.loseSignal(false)
        await shown.library.load()
        try await expect(shown.window, says: ["Resume"], not: ["Offline"])
    }

    @Test func aRefusedSignInKeepsItsBox() async throws {
        let shown = try page(try await start())
        defer { shown.window.isHidden = true }
        server.refuseSignIn()
        await shown.library.load()
        #expect(try await becomes { shown.app.signInNeeded })
        shown.app.isAskingToSignIn = false
        try await expect(shown.window, says: ["sign in again", "Sign In"], not: ["Offline"])
    }

    /// The server is there: Offline would be wrong.
    @Test func whatWaitsForANewSignInIsWaiting() async throws {
        let shown = try page(try await start(unsent: [("b1", "Three Parts", 1080, 0)]))
        defer { shown.window.isHidden = true }
        server.loseSignal(false)
        server.refuseSignIn()
        await shown.library.load()
        #expect(try await becomes { shown.app.signInNeeded })
        shown.app.isAskingToSignIn = false
        try await expect(shown.window, says: ["sign in again", "Waiting"], not: ["Offline"])
    }

    @Test func aRefusedBookIsNotSynced() async throws {
        let app = try await start(unsent: [("b3", "A Lost Book", 60, 3)])
        server.loseSignal(false)
        await app.library?.load()
        let shown = try page(app)
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Audiobooks", "Not Synced"], not: ["Offline"])
    }

    /// Settings says it at any time, and at once.
    @Test func profileHasTheWholeState() async throws {
        let shown = try show(try await start()) { SettingsView(client: $2, navigation: Navigation(), isWide: false) }
        defer { shown.window.isHidden = true }
        shown.window.frame.size.height = 1500
        try await expect(shown.window, says: ["Sync", "All on your server"], not: ["Offline"])
        let away = try show(try await start(unsent: [("b1", "Three Parts", 1080, 0)])) { SettingsView(client: $2, navigation: Navigation(), isWide: false) }
        defer { away.window.isHidden = true }
        away.window.frame.size.height = 1500
        try await expect(away.window, says: ["Offline · 18 min"], not: ["All on your server"])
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
        try await expect(shown.window, says: ["All on your server", "Last Synced", "Today"], not: ["Try Again"])
    }

    /// With no other notice in the Library, this is where it says why, and where to try again.
    @Test func withTheServerAwayTheSheetSaysWhyAndTriesAgain() async throws {
        let app = try await start()
        let sync = try #require(app.sync)
        server.loseSignal()
        await app.library?.load()
        let shown = try show(app) { SyncSheet(sync: sync, library: $0, client: $2) }
        defer { shown.window.isHidden = true }
        try await expect(shown.window, says: ["Can't reach your server", "Check your connection", "only downloaded books play", "Try Again"])
        server.loseSignal(false)
        await app.trySyncAgain()
        try await expect(shown.window, says: ["All on your server"], not: ["Try Again"])
    }

    @Test func eachSignHasAShapeAndAWordAndEachStateASentence() {
        let signs = SyncModel.Sign.allCases
        #expect(Set(signs.map(\.symbol)).count == signs.count && Set(signs.map(\.word)).count == signs.count)
        for one in signs { #expect(UIImage(systemName: one.symbol) != nil) }
        let states = SyncModel.State.allCases.map { SyncStatus(state: $0, sign: .waiting, waiting: 1500, refused: 1, isSignInNeeded: false) }
        #expect(Set(states.map(\.spoken)).count == states.count)
    }

    /// Green, red, and gray for what only takes time, all of them easy to read: a small word should have a contrast of 4
    /// or more with what is behind it, a symbol 3. Settings's green is on the symbol only.
    @Test func onlyGoodAndRefusedHaveAColor() {
        for (scheme, backgrounds) in [(ColorScheme.light, Shades.lightBackgrounds), (.dark, Shades.darkBackgrounds)] {
            var mode = EnvironmentValues()
            mode.colorScheme = scheme
            for sign in SyncModel.Sign.allCases {
                let parts = sign.color.resolve(in: mode)
                let seen = RGB(red: Double(parts.red), green: Double(parts.green), blue: Double(parts.blue))
                switch sign {
                case .allThere: #expect(seen.green > seen.red + 50 && seen.green > seen.blue + 50)
                case .refused: #expect(seen.red > seen.green + 50 && seen.red > seen.blue + 50)
                case .syncing, .offline, .waiting: #expect(abs(seen.red - seen.green) < 10 && abs(seen.green - seen.blue) < 10)
                }
                #expect(backgrounds.allSatisfy { seen.contrast(with: $0) >= (sign == .allThere ? 3 : 4) }, "\(sign), \(seen.hex) in \(scheme)")
            }
        }
    }
}
