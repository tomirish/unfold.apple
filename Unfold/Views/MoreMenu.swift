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
        .finishQuestion(isPresented: $asksToFinish) {
            await app.finish?.markFinished()
            closePlayer()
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

extension View {
    /// Asked before the book that is playing is marked as finished.
    func finishQuestion(isPresented: Binding<Bool>, finish: @escaping @MainActor () async -> Void) -> some View {
        confirmationDialog("Mark as finished?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Mark as Finished") { Task { await finish() } }
        } message: {
            Text("The book stops. You can undo it for a few seconds.")
        }
    }
}

/// Mark as Finished, or Mark as Not Finished, for a book anywhere: on its page and in the menu of its cover. Only
/// the book in the player is asked about first, and that one can always be marked as finished.
struct FinishButton: View {
    let bookID: String
    @Binding var asksToFinish: Bool
    /// Known on a page, also for a book of another library.
    var book: MarkedBook?
    @Environment(AppModel.self) private var app

    private var isLoaded: Bool { app.player?.session?.libraryItemId == bookID }

    var body: some View {
        if !isLoaded, app.library?.finished.contains(bookID) == true {
            Button("Mark as Not Finished", systemImage: "arrow.uturn.backward.circle") {
                Task { await app.finish?.markNotFinished(book ?? app.book(toMark: bookID)) }
            }
        } else {
            Button("Mark as Finished", systemImage: "checkmark.circle") {
                if isLoaded { asksToFinish = true } else { Task { await app.finish?.markFinished(book ?? app.book(toMark: bookID)) } }
            }
        }
    }
}

/// What came of something done to a book, over the tabs for a few seconds: one marked as finished or
/// as not finished, with Undo, or why a book is still in Continue Listening. And which book did not play, and why.
struct PlayerNotice: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let marked = app.finish?.marked {
            box {
                Text("“\(marked.title)” is marked as \(marked.isFinished ? "finished" : "not finished")").lineLimit(2)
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
