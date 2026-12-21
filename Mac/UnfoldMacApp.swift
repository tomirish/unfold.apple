import SwiftUI
import UnfoldKit

/// Unfold on the Mac: the same account, library, player and downloads as the phone, in a window
/// with a sidebar and a player bar.
@main
struct UnfoldMacApp: App {
    @State private var app = AppModel.shared

    var body: some Scene {
        WindowGroup {
            MacRootView()
                .environment(app)
                .environment(\.downloadStore, app.downloadStore)
                .frame(minWidth: 820, minHeight: 560)
        }
        .commands { PlaybackCommands(player: app.player) }
    }
}

struct MacRootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let library = app.library, let player = app.player, let client = app.client {
                MacLibraryView(library: library, player: player, client: client)
            } else if app.isStarting {
                ProgressView()
            } else {
                MacSignInView(model: app.signIn)
            }
        }
        .task { await app.start() }
    }
}
