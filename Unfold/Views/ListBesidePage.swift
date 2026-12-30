import SwiftUI

/// A list and what was chosen from it. In a wide window the two are side by side, and the list can be put
/// away: the page has the whole width then. In a narrow one there is the list alone, which pushes the page.
/// `SideListButton` goes in the bar of the one that is there.
struct ListBesidePage<List: View, Page: View>: View {
    let isWide: Bool
    let isListAway: Bool
    /// The two meet in the middle of the window, on an open Duo's fold. Else the list is no wider than it needs.
    var isHalf = false
    @ViewBuilder let list: List
    @ViewBuilder let page: Page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            let half = !isWide ? space.size.width : isHalf ? BookPlace(space.frame(in: .global)).crease : min(400, space.size.width / 2)
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    list
                    if isWide { Divider().ignoresSafeArea() }
                }
                .frame(width: half)
                .opacity(isListAway ? 0 : 1)
                .accessibilityHidden(isListAway)
                if isWide { page.frame(width: space.size.width - (isListAway ? 0 : half)) }
            }
            // The list stays as it is and goes off to the side.
            .frame(width: space.size.width, alignment: .trailing)
            .animation(reduceMotion ? nil : .smooth, value: isListAway)
        }
    }
}

/// Puts the list away, at the list's top right, and brings it back, at the page's top left. With `isOnPage` it
/// does both there.
struct SideListButton: ToolbarContent {
    @Binding var isListAway: Bool
    var isOnPage = false

    var body: some ToolbarContent {
        NearListItem(isLeading: isListAway || isOnPage) {
            Button(isListAway ? "Show List" : "Hide List", systemImage: "sidebar.left") { isListAway.toggle() }
        }
    }
}

/// A button in the bar's corner where list and page meet.
struct NearListItem<Content: View>: ToolbarContent {
    var isLeading = true
    @ViewBuilder let button: Content

    var body: some ToolbarContent {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            // On an open Duo held sideways the system puts the page's buttons at the right edge, away from the list.
            ToolbarItem(placement: isLeading ? .topBarLeading : .topBarPinnedTrailing) { button }.axisBehavior(.horizontalOnly)
        } else {
            ToolbarItem(placement: isLeading ? .topBarLeading : .topBarTrailing) { button }
        }
        #else
        ToolbarItem(placement: isLeading ? .topBarLeading : .topBarTrailing) { button }
        #endif
    }
}
