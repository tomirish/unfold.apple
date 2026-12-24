import SwiftUI
import UnfoldKit

/// Books' covers as one folded strip (`FoldedStrip`): open at one of them and as wide as the page, or an
/// even zigzag that scrolls sideways. A picture only, silent for VoiceOver: whatever shows it names the
/// books in words too.
struct FoldedStripView: View {
    let bookIDs: [String]
    let client: ABSClient
    /// The place of the book that lies open. Nil is the zigzag.
    var open: Int?
    /// A cover's height in the zigzag. An open strip takes its own from the width.
    var side: CGFloat = 84
    /// What a tap on a cover does.
    var tap: ((String) -> Void)?

    var body: some View {
        Group {
            if let open {
                PageWide {
                    GeometryReader { room in
                        let strip = FoldedStrip(count: bookIDs.count, open: open, width: room.size.width)
                        HStack(alignment: .top, spacing: 0) { panels(strip, open: open) }
                    }
                }
            } else {
                let strip = FoldedStrip(count: bookIDs.count, side: side)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 0) { panels(strip, open: nil) }
                }
                .scrollIndicators(.hidden)
                .frame(height: strip.height)
            }
        }
        .accessibilityHidden(true)
    }

    private func panels(_ strip: FoldedStrip, open: Int?) -> some View {
        ForEach(strip.panels, id: \.index) { panel in
            let id = bookIDs[panel.index], isOpen = panel.index == open
            // Not a Button: it would be one without a name.
            FoldedCover(bookID: id, client: client, panel: panel, side: strip.side, height: strip.height, isOpen: isOpen)
                .onTapGesture { tap?(id) }
                .allowsHitTesting(tap != nil)
                .zIndex(isOpen ? 1 : 0)
        }
    }
}

private struct FoldedCover: View {
    let bookID: String
    let client: ABSClient
    let panel: FoldedStrip.Panel
    let side: CGFloat
    let height: CGFloat
    let isOpen: Bool

    var body: some View {
        CoverView(bookID: bookID, client: client, size: side, corner: 0)
            // A book without a cover is see-through.
            .background(.background)
            .overlay { if !isOpen { shade } }
            .transformEffect(panel.transform(side: side))
            .frame(width: panel.width, height: height, alignment: .topLeading)
            .contentShape(.rect)
            .shadow(color: .black.opacity(isOpen ? 0.3 : 0), radius: 8, y: 6)
    }

    /// The light comes from the left: a panel that turns away from it darkens towards its far edge.
    private var shade: some View {
        let falls = panel.right > panel.left
        return LinearGradient(colors: [.black.opacity(falls ? 0.02 : 0.5), .black.opacity(falls ? 0.34 : 0.12)],
                              startPoint: .leading, endPoint: .trailing)
    }
}

/// As wide as the page and as high as an open strip is there.
private struct PageWide: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        return CGSize(width: width, height: FoldedStrip.openHeight(in: width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}
