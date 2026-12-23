import SwiftUI
import UnfoldKit

extension View {
    /// Tapping a widget opens the book on it.
    func opensBookFromWidget(_ app: AppModel) -> some View { modifier(BookFromWidget(app: app)) }
}

/// The player when the book is loaded, else the book's own page. Whatever is open over the library
/// already stays.
private struct BookFromWidget: ViewModifier {
    let app: AppModel
    @State private var isPlayerOpen = false
    @State private var page: Page?

    private struct Page: Identifiable {
        let id: String
    }

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in Task { await open(url) } }
            .fullScreenCover(isPresented: $isPlayerOpen) {
                if let player = app.player, let client = app.client { NowPlayingView(player: player, client: client) }
            }
            .sheet(item: $page) { page in
                if let player = app.player, let client = app.client {
                    NavigationStack {
                        BookView(bookID: page.id, player: player, client: client) { showPlayer() }
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { self.page = nil } }
                            }
                    }
                }
            }
            .onChange(of: app.isSigningOut) {
                isPlayerOpen = false
                page = nil
            }
    }

    private func open(_ url: URL) async {
        await app.start()
        guard let id = WidgetLink.bookID(in: url), let player = app.player, !isSomethingOpen else { return }
        if player.session?.libraryItemId == id { isPlayerOpen = true } else { page = Page(id: id) }
    }

    /// One cover at a time: the page goes first.
    private func showPlayer() {
        page = nil
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            isPlayerOpen = true
        }
    }

    private var isSomethingOpen: Bool {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController }
            .isEmpty == false
    }
}
