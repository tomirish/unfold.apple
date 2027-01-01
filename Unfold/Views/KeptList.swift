import SwiftUI

extension PlayerPanel {
    /// Worth coming back to: a list to browse. The sleep timer is for a moment, and details are read once.
    var isKept: Bool { [.chapters, .bookmarks, .history, .upNext].contains(self) }

    /// The list to come back to, after the open panel changed. The sleep timer closes itself once a time is
    /// picked: what was open before it stays kept.
    static func kept(_ kept: PlayerPanel?, from old: PlayerPanel?, to new: PlayerPanel?) -> PlayerPanel? {
        if let new { return new.isKept ? new : kept }
        return old?.isKept == true ? nil : kept
    }
}

/// The wide player comes back with the list it was left with. Only that layout has this, so a sheet elsewhere
/// neither comes back nor changes what is kept.
struct KeptList: ViewModifier {
    static let key = "playerList"
    private static let begunKey = "playerListBegun"
    @Binding var panel: PlayerPanel?
    /// The player has only just opened, and nobody chose a list yet.
    @Binding var isOpening: Bool
    /// Whether there is anything in this list for the book playing.
    let has: (PlayerPanel) -> Bool
    @AppStorage(Self.key) private var kept: PlayerPanel?

    func body(content: Content) -> some View {
        content
            .onAppear {
                if isOpening, panel == nil, let kept, has(kept) {
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) { panel = kept }
                }
                isOpening = false
                // A list that was open before counts too: opened by its own button, or brought along from a sheet.
                kept = .kept(kept, from: nil, to: panel)
            }
            .onChange(of: panel) { old, new in kept = .kept(kept, from: old, to: new) }
    }

    /// Once for each start: until the first one of the Mac's player nothing was kept, and that looks like a list that was closed.
    static func beginWithChapters(in defaults: UserDefaults) {
        guard !defaults.bool(forKey: begunKey) else { return }
        defaults.set(true, forKey: begunKey)
        defaults.set(PlayerPanel.chapters.rawValue, forKey: key)
    }
}
