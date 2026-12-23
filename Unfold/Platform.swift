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
#endif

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

    /// The text on a prominent button, dark or light by what reads on the accent.
    func onAccent() -> some View { modifier(OnAccent()) }

    /// A small title in the bar where the platform has one.
    @ViewBuilder func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

/// The Mac takes the accent off the buttons of a window that isn't in front, and the text with it.
private struct OnAccent: ViewModifier {
    #if os(macOS)
    @Environment(\.appearsActive) private var isInFront
    #else
    private let isInFront = true
    #endif

    func body(content: Content) -> some View {
        content.foregroundStyle(isInFront ? Color("OnAccent") : .primary)
    }
}
