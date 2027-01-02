import SwiftUI
import UnfoldKit

#if canImport(UIKit)
import UIKit

/// The image type of the platform: UIImage on iPhone, iPad and Apple TV, NSImage on the Mac.
typealias PlatformImage = UIImage

extension Image {
    init(platform image: PlatformImage) { self.init(uiImage: image) }
}
#else
import AppKit

typealias PlatformImage = NSImage

extension Image {
    init(platform image: PlatformImage) { self.init(nsImage: image) }
}

extension NSColor {
    /// The Mac's own for what these are on the iPhone.
    static let systemBackground = windowBackgroundColor
    static let secondarySystemBackground = controlBackgroundColor
}
#endif

/// What this device is called in a sentence: "iPhone", "iPad", "Mac".
@MainActor var deviceName: String {
    #if os(macOS)
    "Mac"
    #else
    UIDevice.current.localizedModel
    #endif
}

extension EnvironmentValues {
    /// Where downloads live, so a cover can come from the device with no connection.
    @Entry var downloadStore: DownloadStore?
}

extension View {
    /// A field for a name or an address: no capitals, no autocorrect.
    @ViewBuilder func plainEntry() -> some View {
        #if os(iOS) || os(tvOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }

    /// A row to tap in a list. The Mac would draw a button there with a border.
    @ViewBuilder func rowButton() -> some View {
        #if os(macOS)
        buttonStyle(.plain)
        #else
        self
        #endif
    }

    /// Buttons of a symbol or a word alone, in the accent. The Mac would put each in a frame, or make it gray.
    @ViewBuilder func tintedButtons() -> some View {
        #if os(macOS)
        buttonStyle(.plain).foregroundStyle(.tint)
        #else
        self
        #endif
    }

    /// A menu that is its symbol or its word alone. The Mac would put it in a frame, with an arrow.
    @ViewBuilder func plainMenu() -> some View {
        #if os(macOS)
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        #else
        self
        #endif
    }

    /// Nothing is drawn where a page goes on under the bar. The Mac puts a haze there, which shows on the player's colors.
    @ViewBuilder func clearUnderBar() -> some View {
        #if os(macOS)
        scrollEdgeEffectHidden(true, for: .top)
        #else
        self
        #endif
    }

    /// A row of one line in a list, as high as is easy to hit. The Mac's are as low as the line.
    @ViewBuilder func lineOfList() -> some View {
        #if os(macOS)
        padding(.vertical, 5).contentShape(.rect)
        #else
        self
        #endif
    }

    /// The text on a prominent button, dark or light by what reads on the accent.
    func onAccent() -> some View { modifier(OnAccent()) }

    /// A small title in the bar where the platform has one.
    /// The cards of a list begin and end where those of the other pages do.
    @ViewBuilder func inPageColumn() -> some View {
        #if os(iOS)
        modifier(PageColumn())
        #else
        self
        #endif
    }

    /// What the window is called on the Mac. Elsewhere the page says it itself.
    @ViewBuilder func windowTitle(_ title: String) -> some View {
        #if os(macOS)
        navigationTitle(title)
        #else
        self
        #endif
    }

    /// A new list for the first rows: into one that stood there empty the Mac puts them with the height of one line, squashed.
    @ViewBuilder func fillsLate(isEmpty: Bool) -> some View {
        #if os(macOS)
        id(isEmpty)
        #else
        self
        #endif
    }

    /// A large one, also on top of a page with a small one.
    @ViewBuilder func largeTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.large)
        #else
        self
        #endif
    }

    @ViewBuilder func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

/// The Mac takes the accent off a button that can't be pressed, and off all buttons of a window that
/// isn't in front. The text goes back to the usual colour with it.
private struct OnAccent: ViewModifier {
    #if os(macOS)
    @Environment(\.appearsActive) private var isInFront
    @Environment(\.isEnabled) private var isEnabled
    private var hasAccent: Bool { isInFront && isEnabled }
    #else
    private let hasAccent = true
    #endif

    func body(content: Content) -> some View {
        content.foregroundStyle(hasAccent ? Color("OnAccent") : .primary)
    }
}

#if os(iOS)
/// Margins of its own let a list go on below the side a closed Duo keeps free, so they have that in them.
private struct PageColumn: ViewModifier {
    @State private var side = EdgeInsets()

    func body(content: Content) -> some View {
        content
            .contentMargins(.leading, 16 + side.leading, for: .scrollContent)
            .contentMargins(.trailing, 16 + side.trailing, for: .scrollContent)
            .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { side = $0 }
    }
}
#endif
