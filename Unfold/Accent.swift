import SwiftUI
import UnfoldKit

extension EnvironmentValues {
    /// The accent where a color is needed and `.tint` won't do. `Color.accentColor` is always the
    /// asset catalog's, whatever was picked.
    @Entry var accent = Color("AccentColor")
}

// The Apple TV has no color to pick.
#if !os(tvOS)
extension Shades {
    /// The one of the two that goes with the mode it is seen in.
    var color: Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { NSColor($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark.color : light.color) })
        #else
        Color(uiColor: UIColor { UIColor($0.userInterfaceStyle == .dark ? dark.color : light.color) })
        #endif
    }
}

extension View {
    /// The picked color for everything in this window. Nil leaves Unfold's own.
    func accent(_ picked: Shades?) -> some View {
        tint(picked?.color)
            .environment(\.accent, picked?.color ?? Color("AccentColor"))
            #if os(iOS)
            .background { WindowTint(color: UIColor(picked?.color ?? Color("AccentColor"))).accessibilityHidden(true) }
            #endif
    }
}
#endif

#if os(iOS)
/// Alerts, menus and the search field are UIKit's, and take the window's color.
private struct WindowTint: UIViewRepresentable {
    let color: UIColor

    func makeUIView(context: Context) -> TintView { TintView() }
    func updateUIView(_ view: TintView, context: Context) { view.color = color }

    final class TintView: UIView {
        var color: UIColor? { didSet { window?.tintColor = color } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.tintColor = color
        }
    }
}
#endif
