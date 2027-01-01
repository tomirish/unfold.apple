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

#if os(macOS)
extension FocusedValues {
    /// Adds a bookmark where the book is. From the More menu of the window in front, which says how it went.
    @Entry var addBookmark: (() -> Void)?
}
#endif

/// The Controls menu on iPad and Mac, with the keys a keyboard player expects. The Mac's has the sleep timer and the speed too.
struct PlaybackCommands: Commands {
    let player: Player?
    #if os(macOS)
    @FocusedValue(\.addBookmark) private var addBookmark
    #endif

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
            #if os(macOS)
            Divider()
            Button("Add Bookmark") { addBookmark?() }
                .keyboardShortcut("d")
                .disabled(addBookmark == nil)
            Menu("Sleep Timer") { if let player { SleepChoices(player: player) } }.disabled(player?.session == nil)
            Menu("Speed") { if let player { SpeedChoices(player: player) } }.disabled(player?.session == nil)
            #endif
        }
    }
}
