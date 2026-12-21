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

    /// A small title in the bar where the platform has one.
    @ViewBuilder func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
