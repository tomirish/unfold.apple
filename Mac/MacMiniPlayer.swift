import SwiftUI
import UnfoldKit

/// The mini player: a small window over those of every app, in the place of the big one. There is never one beside the
/// other: this puts the big window away as it opens, and goes when one is opened.
struct MacMiniPlayer: View {
    static let id = "mini-player"
    /// The title bar is not seen, and the window is higher by it all the same.
    private static let titleBar: CGFloat = 32
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @State private var isPointedAt = false

    var body: some View {
        HStack(spacing: 14) {
            if let player = app.player, let client = app.client, let session = player.session {
                CoverView(bookID: session.libraryItemId, client: client, size: 118, corner: 10)
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.displayTitle ?? "").font(.headline).padding(.trailing, 30)
                    Text(player.chapter?.title ?? session.displayAuthor ?? "").font(.subheadline).foregroundStyle(.secondary)
                    transport(player).frame(maxWidth: .infinity, maxHeight: .infinity)
                    ChapterSlider(player: player, hasLines: false)
                }
                .lineLimit(1)
            } else {
                // The next book may be on its way.
                Text("Nothing Playing").foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
        .padding(15)
        .frame(width: 430, height: 148)
        .overlay(alignment: .topTrailing) {
            Button("Show Library", systemImage: "arrow.up.left.and.arrow.down.right") { openWindow(id: MacRootView.id) }
                .help("Show Library")
                .padding(15)
        }
        .overlay(alignment: .topLeading) { close }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .contentShape(.rect)
        .onHover { isPointedAt = $0 }
        .gesture(WindowDragGesture())
        // The first click counts, while another app is in front. That is also why the colors stay.
        .allowsWindowActivationEvents()
        .environment(\.appearsActive, true)
        .padding(.top, -Self.titleBar)
        .toolbarVisibility(.hidden, for: .windowToolbar)
        .onAppear {
            app.isMiniOpen = true
            // The system may open this one again at launch. The start is in the big window, and so is the sign-in.
            if app.player == nil { openWindow(id: MacRootView.id) } else { dismissWindow(id: MacRootView.id) }
        }
        .onDisappear { app.isMiniOpen = false }
        .onChange(of: app.player == nil) { _, isSignedOut in
            if isSignedOut, app.isMiniOpen { openWindow(id: MacRootView.id) }
        }
    }

    private func transport(_ player: Player) -> some View {
        HStack(spacing: 28) {
            SkipButton(player: player, isForward: false)
            MacPlayButton(player: player).font(.system(size: 42))
            SkipButton(player: player, isForward: true)
        }
        .tintedButtons()
        .font(.system(size: 24))
    }

    /// Seen only while the pointer is on the window. Escape is its key all the time.
    private var close: some View {
        Button("Close", systemImage: "xmark.circle.fill") { dismissWindow(id: Self.id) }
            .keyboardShortcut(.cancelAction)
            .help("Close")
            .font(.system(size: 18))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, .black.opacity(0.6))
            .padding(6)
            .opacity(isPointedAt || hasVoiceOver ? 1 : 0)
    }
}
