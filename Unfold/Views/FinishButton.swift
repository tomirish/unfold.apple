import SwiftUI
import UnfoldKit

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
