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
                .environment(app)
                .environment(\.downloadStore, app.downloadStore)
        }
        .onChange(of: phase) { _, now in
            if now == .active { Task { await app.sendOfflineListening() } }
        }
    }
}

extension EnvironmentValues {
    /// Where downloads live, so a cover can come from the phone with no connection.
    @Entry var downloadStore: DownloadStore?
}
