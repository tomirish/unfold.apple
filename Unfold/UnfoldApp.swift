import SwiftUI
import UnfoldKit

@main
struct UnfoldApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var app = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                // Before the environment: what it opens over the app reads that too.
                .opensBookFromWidget(app)
                .environment(app)
                .environment(\.downloadStore, app.downloadStore)
        }
        .onChange(of: phase) { _, now in
            if now == .active { Task {
                await app.cameToFront()
                WidgetBridge.shared?.update(always: true)
            } }
        }
        .commands { PlaybackCommands(player: app.player) }
    }
}
