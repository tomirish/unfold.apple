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
    @Binding var panel: PlayerPanel?
    @Environment(AppModel.self) private var app
    @Environment(\.closePlayer) private var closePlayer
    @Environment(\.openSeries) private var openSeries
    @State private var asksToFinish = false
    @State private var problem: String?

    var body: some View {
        Menu("More", systemImage: "ellipsis.circle") {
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
        .confirmationDialog("Mark as finished?", isPresented: $asksToFinish, titleVisibility: .visible) {
            Button("Mark as Finished") {
                Task {
                    await app.finish?.markFinished()
                    closePlayer()
                }
            }
        } message: {
            Text("The book stops. You can undo it for a few seconds.")
        }
        .alert("Couldn't Do That", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func toggle(_ kind: PlayerPanel) { panel = panel == kind ? nil : kind }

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

/// What came of something done from the player's menu, over the tabs for a few seconds: a book marked
/// as finished, with Undo, or why a book is still in Continue Listening. And which book did not play, and why.
struct PlayerNotice: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let marked = app.finish?.marked {
            box {
                Text("“\(marked.title)” is marked as finished").lineLimit(2)
                Spacer()
                Button("Undo") { Task { await app.finish?.undo() } }.bold()
            }
            .task(id: marked) { await afterAWhile { app.finish?.forget() } }
        } else if let problem = app.problem ?? app.upNext?.problem ?? app.playProblem {
            box {
                Text(problem)
                Spacer()
                Button("OK", action: forget).bold()
            }
            .task(id: problem) { await afterAWhile(forget) }
        }
    }

    private func forget() {
        app.problem = nil
        app.upNext?.problem = nil
        app.forgetPlayProblem()
    }

    private func box(@ViewBuilder content: () -> some View) -> some View {
        HStack(content: content)
            .font(.subheadline)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .padding(.horizontal)
            .padding(.bottom, 8)
            .accessibilityElement(children: .contain)
    }

    private func afterAWhile(_ end: () -> Void) async {
        try? await Task.sleep(for: .seconds(8))
        if !Task.isCancelled { end() }
    }
}
