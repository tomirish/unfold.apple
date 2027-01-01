import SwiftUI
import UnfoldKit

extension FocusedValues {
    /// Of the window in front, while its library is there.
    @Entry var navigation: Navigation?
    /// Puts the cursor in its search field.
    @Entry var findInLibrary: (() -> Void)?
}

/// The Go menu, with a key for each of the main pages, and Find in the Edit menu.
struct MacCommands: Commands {
    let player: Player?
    @FocusedValue(\.navigation) private var navigation
    @FocusedValue(\.findInLibrary) private var find

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Find in Library") { find?() }
                .keyboardShortcut("f")
                .disabled(find == nil)
        }
        CommandMenu("Go") {
            Group {
                page("All Books", .list(.books), "1")
                page("Series", .list(.series), "2")
                page("Authors", .list(.authors), "3")
                page("Up Next", .list(.upNext), "4")
                page("Downloads", .list(.downloads), "5")
                page("Profile", .profile, "6")
                Divider()
                Button("Now Playing") { navigation?.openPlayer(isWide: false) }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                    .disabled(player?.session == nil)
            }
            .disabled(navigation == nil)
        }
    }

    private func page(_ title: String, _ row: SidebarPage, _ key: KeyEquivalent) -> some View {
        Button(title) { navigation?.sidebarRow = row }.keyboardShortcut(key)
    }
}
