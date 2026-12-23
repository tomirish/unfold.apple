import SwiftUI
import UnfoldKit

#if os(iOS)
import UIKit

/// Whether someone is typing, so that Space types a space, in a password too.
@MainActor
@Observable
final class Typing {
    static let shared = Typing()
    private(set) var isTyping = false

    init() {
        let center = NotificationCenter.default
        for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isTyping = true }
            }
        }
        for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isTyping = false }
            }
        }
    }
}
#endif

/// The Controls menu on iPad and Mac, with the keys a keyboard player expects.
struct PlaybackCommands: Commands {
    let player: Player?

    private var space: KeyboardShortcut? {
        #if os(iOS)
        if Typing.shared.isTyping { return nil }
        #endif
        return KeyboardShortcut(.space, modifiers: [])
    }

    var body: some Commands {
        CommandMenu("Controls") {
            Button(player?.isPlaying == true ? "Pause" : "Play") { Task { await player?.toggle() } }
                .keyboardShortcut(space)
            Divider()
            Button("Back \(player?.settings.skipBack ?? 15) Seconds") { player?.skipBack() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button("Forward \(player?.settings.skipForward ?? 30) Seconds") { player?.skipForward() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Divider()
            Button("Previous Chapter") { player?.previousChapter() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
            Button("Next Chapter") { player?.nextChapter() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
        }
    }
}
