import SwiftUI
import UnfoldKit

/// Unfold on the Mac: the same account, library, player and downloads as the phone, in a window
/// with a sidebar and a player bar.
@main
struct UnfoldMacApp: App {
    @State private var app = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup(id: MacRootView.id) {
            MacRootView()
                .environment(app)
                .environment(\.downloadStore, app.downloadStore)
                .accent(app.appearance.picked)
                .frame(minWidth: 820, minHeight: 560)
        }
        .onChange(of: phase) { _, now in
            if now == .active { Task { await app.cameToFront() } }
        }
        .commands {
            PlaybackCommands(player: app.player)
            MacCommands(player: app.player)
        }
        Window("Mini Player", id: MacMiniPlayer.id) { MacMiniPlayer().environment(app).environment(\.downloadStore, app.downloadStore).accent(app.appearance.picked) }
            .windowStyle(.hiddenTitleBar)
            .windowLevel(.floating)
            .windowResizability(.contentSize)
            .defaultPosition(.topTrailing)
            .defaultLaunchBehavior(.suppressed)
            .commandsRemoved()
        WindowGroup(for: OpenedBookFile.self) { $file in
            if let file { MacFileWindow(file: file).environment(app).environment(\.downloadStore, app.downloadStore).accent(app.appearance.picked) }
        }
        .defaultSize(width: 1000, height: 780)
        .restorationBehavior(.disabled)
        .commandsRemoved()
        Window("Users", id: MacUsersWindow.id) { MacUsersWindow().environment(app).accent(app.appearance.picked) }
            .defaultSize(width: 480, height: 480)
            .restorationBehavior(.disabled)
            .commandsRemoved()
        Settings { MacSettings().environment(app).environment(\.downloadStore, app.downloadStore).accent(app.appearance.picked) }
    }
}

/// A PDF or an ebook beside the library, for as long as the account is open.
struct MacFileWindow: View {
    let file: OpenedBookFile
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let library = app.library, let player = app.player, let client = app.client {
                BookFileScreen(file: file, library: library, player: player, client: client, app: app, openPlayer: nil)
            }
        }
        .frame(minWidth: 480, minHeight: 420)
        .onChange(of: app.isSigningOut) { dismiss() }
    }
}

struct MacRootView: View {
    static let id = "library"
    @Environment(AppModel.self) private var app
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        @Bindable var app = app
        Group {
            if let library = app.library, let browse = app.browse, let player = app.player, let client = app.client {
                MacLibraryView(library: library, browse: browse, player: player, client: client)
            } else if app.isStarting {
                ProgressView()
            } else {
                MacSignInView(model: app.signIn)
            }
        }
        .sheet(isPresented: $app.isAskingToSignIn) { MacSignInView(model: app.signIn, isAgain: true) }
        // Only when it is there: a window that never was is made by this, and would put this one away.
        .onAppear { if app.isMiniOpen { dismissWindow(id: MacMiniPlayer.id) } }
        .task { await app.start() }
    }
}
