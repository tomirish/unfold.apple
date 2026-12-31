import SwiftUI
import UnfoldKit

/// Which book of a series lies open in the strip above its books. `Navigation` holds it: the page is
/// made anew when a Duo is folded or opened. Only small views read it.
@MainActor
@Observable
final class StripPlace {
    /// Nil until the strip was touched: the book the button plays, whichever that becomes.
    private(set) var open: Int?
    /// Where the strip was sent, for the strip to go there.
    private(set) var sent: Trip?

    struct Trip: Equatable {
        fileprivate let id = UUID()
        /// A fraction between two books.
        let place: CGFloat
        let glides: Bool
    }

    /// The strip was moved by hand and is at this book.
    func slid(to book: Int) {
        if open != book { open = book }
    }

    func go(to place: CGFloat, glides: Bool) {
        slid(to: Int(place.rounded()))
        sent = Trip(place: place, glides: glides)
    }
}

/// The covers of a series as one strip that slides under the finger, from edge to edge of the screen
/// (`SlidingStrip`). It opens at the book the button plays. A tap on a folded cover unfolds it, one on the
/// open cover goes to the book. A view of its own: it follows the places.
struct SeriesStrip: View {
    let shelf: Shelf
    let tools: LibraryTools
    let place: StripPlace

    var body: some View {
        let next = shelf.nextIndex(in: tools.library.progress)
        StripRoom {
            GeometryReader { column in
                GeometryReader { screen in
                    SlidingStripView(bookIDs: shelf.entries.map(\.id), client: tools.client, next: next,
                                     strip: SlidingStrip(count: shelf.count, width: column.size.width),
                                     margin: (screen.size.width - column.size.width) / 2, place: place) { tools.open(.book($0)) }
                }
                .containerRelativeFrame(.horizontal)
                .frame(width: column.size.width)
            }
        }
        .accessibilityHidden(true)
        .overlay { StripVoice(shelf: shelf, tools: tools, next: next, place: place) }
    }
}

extension Shelf {
    /// The place in the series of the book its button plays.
    func nextIndex(in places: [String: MediaProgress]) -> Int {
        let id = next(in: places)?.book.id
        return entries.firstIndex { $0.id == id } ?? 0
    }
}

/// What the finger does with the strip. Not observed: it changes with every frame.
@MainActor private final class Hand {
    var offset: CGFloat = 0
    /// Until the strip lies still after it.
    var isMoving = false
    /// On its way to where it was sent.
    var glides = false
    /// Where the strip was sent last, until a finger moves it.
    var sent: CGFloat?
    var check: Task<Void, Never>?
}

struct SlidingStripView: View {
    let bookIDs: [String]
    let client: ABSClient
    let next: Int
    let strip: SlidingStrip
    /// From the edge of the screen to the page's column.
    let margin: CGFloat
    let place: StripPlace
    let tap: (String) -> Void
    @State private var position = ScrollPosition()
    @State private var hand = Hand()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var slides: Bool { strip.travel > 0 }
    private var open: Int { place.open ?? next }

    var body: some View {
        ScrollView(.horizontal) {
            StripCovers(bookIDs: bookIDs, client: client, strip: strip, margin: margin, jumps: reduceMotion,
                        still: slides ? nil : CGFloat(open))
                .animation(slides || reduceMotion ? nil : .snappy, value: open)
                // Said, not guessed from the covers that are there: the first frame needs it.
                .frame(width: strip.length, alignment: .leading)
                .contentShape(.rect)
                // Not Buttons: they would be some without a name.
                .onTapGesture { tapped($0.x) }
                .padding(.horizontal, margin)
        }
        .coordinateSpace(.named(StripCovers.space))
        .scrollIndicators(.hidden)
        .scrollDisabled(!slides)
        .scrollTargetBehavior(BookByBook(strip: strip, hand: hand))
        .scrollPosition($position)
        // Not under the buttons beside the page of an open Duo.
        .clipped()
        // There from the first frame on.
        .defaultScrollAnchor(UnitPoint(x: strip.count > 1 ? CGFloat(open) / CGFloat(strip.count - 1) : 0, y: 0), for: .initialOffset)
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x + $0.contentInsets.leading }) { _, offset in
            hand.offset = offset
            if hand.isMoving { place.slid(to: strip.book(slid: offset)) }
            checkPlace()
        }
        .onScrollPhaseChange { _, phase in
            hand.glides = phase == .animating
            switch phase {
            case .interacting:
                hand.isMoving = true
                hand.sent = nil
                place.slid(to: strip.book(slid: hand.offset))
            case .idle, .animating: hand.isMoving = false
            default: break
            }
            checkPlace()
        }
        .onChange(of: place.sent) { _, trip in
            if let trip { go(to: trip.place, glides: trip.glides) }
        }
        // Until it was touched it follows the book the button plays.
        .onChange(of: next) { if place.open == nil { go(to: CGFloat(next), glides: false) } }
        // The page has another size, or the series another book: the same one stays open. Only when the
        // scroll view has the size too, or the strip stops where the old one ended.
        .onScrollGeometryChange(for: CGSize.self, of: { CGSize(width: $0.contentSize.width, height: $0.containerSize.width) }) { _, _ in
            go(to: CGFloat(open), glides: false)
            checkPlace()
        }
    }

    private func go(to book: CGFloat, glides: Bool) {
        guard slides else { return }
        hand.sent = book
        withAnimation(glides && !reduceMotion ? .snappy : nil) { position.scrollTo(x: strip.offset(at: book)) }
    }

    /// When the page changes size, SwiftUI moves the strip by a rule of its own, and now and then drops the
    /// place it was sent to meanwhile. Once the strip lies still it is sent there again.
    private func checkPlace() {
        hand.check?.cancel()
        guard slides, !hand.isMoving, !hand.glides else { return }
        hand.check = Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            let book = hand.sent ?? CGFloat(open)
            if abs(hand.offset - strip.offset(at: book)) > 0.5 { go(to: book, glides: false) }
        }
    }

    private func tapped(_ x: CGFloat) {
        let now = slides ? strip.place(slid: hand.offset) : CGFloat(open)
        guard let book = strip.book(under: x, at: now) else { return }
        if book == Int(now.rounded()) {
            tap(bookIDs[book])
        } else {
            place.go(to: CGFloat(book), glides: true)
        }
    }
}

/// Let go, the strip stops with a cover lying open. Where it is sent, it goes: a finger along the progress
/// line sends it between two books as well.
private struct BookByBook: ScrollTargetBehavior {
    let strip: SlidingStrip
    let hand: Hand

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard MainActor.assumeIsolated({ hand.isMoving }) else { return }
        target.rect.origin.x = strip.offset(at: CGFloat(strip.book(slid: target.rect.minX)))
    }
}

/// The covers. While the strip slides nothing here is worked out again but where each cover is drawn.
private struct StripCovers: View, Animatable {
    nonisolated static let space = "series strip"

    let bookIDs: [String]
    let client: ABSClient
    let strip: SlidingStrip
    let margin: CGFloat
    /// With Reduce Motion a cover is open or folded, and nothing between.
    let jumps: Bool
    /// What is open in a strip that doesn't slide.
    var still: CGFloat?

    nonisolated var animatableData: CGFloat {
        get { still ?? 0 }
        set { if still != nil { still = newValue } }
    }

    var body: some View {
        LazyHStack(alignment: .top, spacing: 0) {
            ForEach(Array(bookIDs.enumerated()), id: \.element) { index, id in
                let at = Place(index: index, strip: strip, margin: margin, jumps: jumps, still: still)
                CoverView(bookID: id, client: client, size: strip.side, corner: 0)
                    // A book without a cover is see-through.
                    .background(.background)
                    .overlay { FoldShade(falls: index.isMultiple(of: 2)).visualEffect { $0.opacity(at.shade($1)) } }
                    .visualEffect { $0.transformEffect(at.transform($1)) }
                    // As wide as when it is folded, so that only the covers on the screen are asked for.
                    .frame(width: index == strip.count - 1 ? strip.side : strip.fold, height: strip.height, alignment: .topLeading)
            }
        }
    }

    /// Where a cover is drawn, told by how far its place in the strip has slid.
    private struct Place {
        let index: Int
        let strip: SlidingStrip
        let margin: CGFloat
        let jumps: Bool
        let still: CGFloat?

        private func open(_ cover: GeometryProxy) -> CGFloat {
            let start = margin + CGFloat(index) * strip.fold
            let place = still ?? strip.place(slid: start - cover.frame(in: .named(StripCovers.space)).minX)
            return jumps ? place.rounded() : place
        }

        func shade(_ cover: GeometryProxy) -> CGFloat { 1 - strip.openness(of: index, at: open(cover)) }

        func transform(_ cover: GeometryProxy) -> CGAffineTransform {
            let place = open(cover), panel = strip.panel(index, at: place)
            var lay = panel.transform(side: strip.side)
            // A hair under the next one: no seam of the page shows between two that move.
            if index < strip.count - 1 { lay.a += 0.5 / strip.side }
            lay.tx = strip.left(of: index, at: place) - CGFloat(index) * strip.fold
            return lay
        }
    }
}

/// The strip for VoiceOver: one item that goes from book to book.
private struct StripVoice: View {
    let shelf: Shelf
    let tools: LibraryTools
    let next: Int
    let place: StripPlace

    var body: some View {
        let open = min(place.open ?? next, shelf.count - 1)
        if open >= 0 {
            let book = shelf.entries[open].book
            Color.clear
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel("Covers")
                .accessibilityValue("Book \(open + 1) of \(shelf.count), \(book.title)")
                .accessibilityHint("Opens the book")
                .accessibilityAdjustableAction { direction in
                    let to = direction == .increment ? open + 1 : open - 1
                    if (0..<shelf.count).contains(to) { place.go(to: CGFloat(to), glides: false) }
                }
                .accessibilityAction { tools.open(.book(book.id)) }
        }
    }
}

/// As wide as the page and as high as the strip is there.
private struct StripRoom: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        return CGSize(width: width, height: SlidingStrip(count: 1, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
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
