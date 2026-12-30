import SwiftUI
import UnfoldKit

extension EnvironmentValues {
    /// Closes the player when it lies over everything, for when its book is taken out of it.
    @Entry var closePlayer: @MainActor () -> Void = {}
}

/// The three dots in the player: what is wanted now and then of the book playing.
///
/// It takes a binding, not a closure: with a closure a slow press in the open menu was lost while a book played.
struct MoreMenu: View {
    let player: Player
    let client: ABSClient
    let bookmarks: BookmarksModel?
    @Binding var panel: PlayerPanel?
    /// In the player's bar, where the button is round already.
    var isInBar = false
    @Environment(AppModel.self) private var app
    @Environment(\.closePlayer) private var closePlayer
    @Environment(\.openSeries) private var openSeries
    @State private var asksToFinish = false
    @State private var problem: String?
    @State private var bookmarkProblem: String?
    /// The button says so for a moment after a bookmark was added.
    @State private var isBookmarked = false

    var body: some View {
        Menu("More", systemImage: (isBookmarked ? "checkmark" : "ellipsis") + (isInBar ? "" : ".circle")) {
            PDFButton(player: player)
            Button("Add Bookmark", systemImage: "bookmark.fill") { Task { await addBookmark() } }
                .disabled(bookmarks == nil)
            Button(PlayerPanel.bookmarks.title, systemImage: PlayerPanel.bookmarks.symbol) { toggle(.bookmarks) }
            Divider()
            Button(PlayerPanel.history.title, systemImage: PlayerPanel.history.symbol) { toggle(.history) }
            series
            Button("Book Details", systemImage: PlayerPanel.details.symbol) { toggle(.details) }
            if let id = player.session?.libraryItemId {
                download(id)
                Divider()
                Button("Mark as Finished", systemImage: "checkmark.circle") { asksToFinish = true }
                Button("Remove from Continue Listening", systemImage: "minus.circle") { Task { await remove(id) } }
            }
        }
        .finishQuestion(isPresented: $asksToFinish) {
            await app.finish?.markFinished()
            closePlayer()
        }
        .alert("Couldn't Do That", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
        .alert("Couldn't Add the Bookmark", isPresented: Binding(get: { bookmarkProblem != nil }, set: { if !$0 { bookmarkProblem = nil } })) {
            Button("OK") {}
        } message: {
            Text(bookmarkProblem ?? "")
        }
    }

    private func toggle(_ kind: PlayerPanel) { panel = panel == kind ? nil : kind }

    private func addBookmark() async {
        guard let bookmarks else { return }
        let title = BookmarksModel.defaultTitle(at: player.elapsed, chapters: player.chapters)
        guard await bookmarks.add(at: player.elapsed, title: title) else {
            bookmarkProblem = bookmarks.error?.message
            return
        }
        AccessibilityNotification.Announcement("Bookmark added").post()
        isBookmarked = true
        try? await Task.sleep(for: .seconds(2))
        isBookmarked = false
    }

    @ViewBuilder private var series: some View {
        let places = player.session.flatMap { app.browse?.series(of: $0.libraryItemId) } ?? []
        if let openSeries {
            ForEach(places, id: \.series) { place in
                let name = place.series ?? ""
                Button(places.count == 1 ? "View Series" : "View \(name)", systemImage: "books.vertical") {
                    openSeries(Shelf.id(.series, name))
                }
            }
        }
    }

    /// Only what is short: a download under way and its problems are on the book's page.
    @ViewBuilder private func download(_ id: String) -> some View {
        switch app.downloads.state(of: id) {
        case .none:
            Button("Download", systemImage: "arrow.down.circle") {
                Task {
                    do {
                        await app.downloads.download(try await client.book(id), client: client)
                    } catch {
                        problem = SignInModel.message(for: error)
                    }
                }
            }
        case .downloaded:
            Button("Downloaded", systemImage: "arrow.down.circle.fill") {}.disabled(true)
        default:
            Button("Downloading", systemImage: "arrow.down.circle.dotted") {}.disabled(true)
        }
    }

    /// The book leaves the player with this, and the menu with it: what goes wrong is told over the tabs.
    private func remove(_ id: String) async {
        closePlayer()
        if let error = await app.library?.removeFromContinueListening(id, player: player, client: client) {
            app.problem = "Couldn't remove it from Continue Listening. " + error.message
        }
    }
}
