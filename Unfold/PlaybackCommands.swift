import SwiftUI
import UnfoldKit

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
