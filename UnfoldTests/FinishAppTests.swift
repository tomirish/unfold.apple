import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// Mark as Finished on a book's page, for a book that is not in the player.
@MainActor
@Suite(.serialized)
struct FinishAppTests {
    private func open() async throws -> AppModel {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: SeriesServer(), downloadStore: store) { SilentEngine() }
        await app.start()
        await app.library?.load()
        await app.upNext?.refresh()
        return app
    }

    private func expect(_ page: some View, of app: AppModel, says wanted: [String], not unwanted: [String] = [],
                        at place: SourceLocation = #_sourceLocation) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: page.environment(app))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await UnfoldTests.expect(window, says: wanted, not: unwanted, at: place)
    }

    @Test func thePageFollowsTheMarkAndUndo() async throws {
        let app = try await open()
        let player = try #require(app.player), client = try #require(app.client), library = try #require(app.library), finish = try #require(app.finish)
        let page = BookView(bookID: "n2", player: player, client: client) {}
        try await expect(page, of: app, says: ["Add to Up Next", "Mark as Finished"], not: ["Listen Again"])
        let book = app.book(toMark: "n2")
        #expect(book == MarkedBook(id: "n2", title: "Book n2", author: "Ben Example", duration: 36_000))
        await finish.markFinished(book)
        #expect(library.finished == ["n2"] && app.upNext?.books.map(\.id) == ["n3", "n4"] && player.session == nil)
        try await expect(page, of: app, says: ["Mark as Not Finished", "Listen Again"])
        try await expect(PlayerNotice(), of: app, says: ["Book n2", "is marked as finished", "Undo"])
        await finish.undo()
        #expect(library.finished.isEmpty && app.upNext?.books.map(\.id) == ["n2", "n3", "n4"] && library.continueListening.map(\.id) == ["n1"])
        // As before it was marked: a book never begun is not resumed.
        try await expect(page, of: app, says: ["Play", "Mark as Finished"], not: ["Resume", "Starts at"])
        await finish.markFinished(book)
        finish.forget()
        await finish.markNotFinished(book)
        try await expect(PlayerNotice(), of: app, says: ["is marked as not finished", "Undo"])
    }

    /// The page over the tabs hides the notice there, so it has its own.
    @Test func aPageOverTheTabsShowsTheNotice() async throws {
        let app = try await open()
        let player = try #require(app.player), client = try #require(app.client), library = try #require(app.library)
        let navigation = Navigation()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: MainView(library: library, player: player, client: client, tappedBook: .constant(nil),
                                                                          navigation: navigation)
            .environment(app).environment(\.downloadStore, app.downloadStore))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        navigation.show("n2", isLoaded: false, isWide: false)
        #expect(try await becomes { window.rootViewController?.presentedViewController != nil })
        try await Task.sleep(for: .seconds(1))
        await app.finish?.markFinished(app.book(toMark: "n2"))
        try await UnfoldTests.expect(window, says: ["is marked as finished", "Undo"])
        // On a small screen the notice may lie over the button.
        app.finish?.forget()
        try await UnfoldTests.expect(window, says: ["Mark as Not Finished"], not: ["Undo"])
        navigation.closeEverything()
        try await Task.sleep(for: .seconds(1))
    }
}
