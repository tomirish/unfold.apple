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
        .commands { PlaybackCommands(player: app.player) }
    }
}

extension EnvironmentValues {
    /// Where downloads live, so a cover can come from the phone with no connection.
    @Entry var downloadStore: DownloadStore?
}

/// The Controls menu on iPad and Mac, with the keys a keyboard player expects.
struct PlaybackCommands: Commands {
    let player: Player?

    var body: some Commands {
        CommandMenu("Controls") {
            Button(player?.isPlaying == true ? "Pause" : "Play") { Task { await player?.toggle() } }
                .keyboardShortcut(.space, modifiers: [])
            Divider()
            Button("Back 15 Seconds") { player?.skip(by: -15) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button("Forward 30 Seconds") { player?.skip(by: 30) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Divider()
            Button("Previous Chapter") { player?.previousChapter() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
            Button("Next Chapter") { player?.nextChapter() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
        }
    }
}
