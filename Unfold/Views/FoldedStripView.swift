import SwiftUI
import UnfoldKit

/// Books' covers as one folded strip (`FoldedStrip`), an even zigzag that scrolls sideways. A picture only,
/// silent for VoiceOver: whatever shows it names the books in words too.
struct FoldedStripView: View {
    let bookIDs: [String]
    let client: ABSClient
    /// A cover's height.
    var side: CGFloat = 84

    var body: some View {
        let strip = FoldedStrip(count: bookIDs.count, side: side)
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(strip.panels, id: \.index) { panel in
                    FoldedCover(bookID: bookIDs[panel.index], client: client, panel: panel, side: strip.side, height: strip.height)
                }
            }
        }
        .scrollIndicators(.hidden)
        .frame(height: strip.height)
        .accessibilityHidden(true)
    }
}

private struct FoldedCover: View {
    let bookID: String
    let client: ABSClient
    let panel: FoldedStrip.Panel
    let side: CGFloat
    let height: CGFloat

    var body: some View {
        CoverView(bookID: bookID, client: client, size: side, corner: 0)
            // A book without a cover is see-through.
            .background(.background)
            .overlay { FoldShade(falls: panel.right > panel.left) }
            .transformEffect(panel.transform(side: side))
            .frame(width: panel.width, height: height, alignment: .topLeading)
    }
}

/// The light comes from the left: a panel that turns away from it darkens towards its far edge.
struct FoldShade: View {
    let falls: Bool

    var body: some View {
        LinearGradient(colors: [.black.opacity(falls ? 0.02 : 0.5), .black.opacity(falls ? 0.34 : 0.12)],
                       startPoint: .leading, endPoint: .trailing)
    }
}
