import CoreGraphics

/// A series' covers as one folded strip with one cover lying open. The strip slides, and the cover it stops
/// on unfolds while the one before folds up. Where that puts every cover, in points; the picture is the
/// screen's.
///
/// `at` is the place in the series that lies open, counted from 0; between two books it is a fraction. The
/// first book lies open at the left of the page, the last at its right, and the others in between.
public struct SlidingStrip: Sendable, Equatable {
    /// A cover on its panel of the folded paper: every one leans the other way and the edges meet.
    public struct Panel: Sendable, Equatable {
        /// The place of its cover among all of them.
        public let index: Int
        public let width: CGFloat
        /// How far each edge hangs below the top of the strip.
        public let left: CGFloat
        public let right: CGFloat

        /// Lays a square cover of this side on the panel, from the strip's top left corner.
        public func transform(side: CGFloat) -> CGAffineTransform {
            CGAffineTransform(a: width / side, b: (right - left) / side, c: 0, d: 1, tx: 0, ty: left)
        }
    }

    public let count: Int
    /// Of the page's column. The strip itself goes on to the edges of the screen.
    public let width: CGFloat
    /// Of a cover.
    public let side: CGFloat
    /// How far a fold hangs below the top.
    public let hang: CGFloat
    /// The width of a folded cover.
    public let fold: CGFloat

    /// Of the strip: a cover and what the folds hang down.
    public var height: CGFloat { side + hang }
    /// All covers, one of them open. The same wherever it is open, and between two as well.
    public var length: CGFloat { count > 0 ? CGFloat(count - 1) * fold + side : 0 }
    /// How far it slides from the first book to the last. A strip that fits has nothing to slide.
    public var travel: CGFloat { max(0, length - width) }

    public init(count: Int, width: CGFloat) {
        self.count = max(0, count)
        self.width = max(0, width)
        side = min(self.width * 0.4, 220).rounded()
        hang = (side * 0.11).rounded()
        guard count > 1 else {
            fold = 0
            return
        }
        // What a fold has when all of them fill the page exactly.
        let filling = (self.width - side) / CGFloat(count - 1), half = (side * 0.5).rounded()
        // One book more than fits would leave the finger a few points for the whole series: such folds are
        // wider, so that each book has a fifth of a cover to slide.
        fold = filling >= half ? min(filling, side * 0.8).rounded(.down) : max(half, (filling + side * 0.2).rounded(.up))
    }

    // MARK: Sliding

    /// How far the strip has slid when this place is open.
    public func offset(at place: CGFloat) -> CGFloat {
        count > 1 ? travel * min(max(0, place), CGFloat(count - 1)) / CGFloat(count - 1) : 0
    }

    /// The place that is open when it has slid this far.
    public func place(slid offset: CGFloat) -> CGFloat {
        travel > 0 ? min(max(0, offset / travel), 1) * CGFloat(count - 1) : 0
    }

    /// The nearest whole place.
    public func book(slid offset: CGFloat) -> Int { Int(place(slid: offset).rounded()) }

    // MARK: Folding

    /// How open a cover is: 1 lies flat, 0 is folded.
    public func openness(of index: Int, at place: CGFloat) -> CGFloat {
        (0..<count).contains(index) ? max(0, 1 - abs(CGFloat(index) - place)) : 0
    }

    /// How far the edge before this cover hangs. A fold keeps its direction wherever the strip is open:
    /// counted from the open cover, all of them would flip with every book. The open one lies half way down.
    private func edge(_ index: Int, at place: CGFloat) -> CGFloat {
        let folded = index.isMultiple(of: 2) ? 0 : hang
        return folded + (hang / 2 - folded) * max(openness(of: index - 1, at: place), openness(of: index, at: place))
    }

    /// Of a cover's left edge, from the strip's.
    public func left(of index: Int, at place: CGFloat) -> CGFloat {
        // The covers up to `place` have taken what an open one has more than a folded one.
        CGFloat(index) * fold + (side - fold) * min(max(0, CGFloat(index) - place), 1)
    }

    public func panel(_ index: Int, at place: CGFloat) -> Panel {
        Panel(index: index, width: fold + (side - fold) * openness(of: index, at: place),
                          left: edge(index, at: place), right: edge(index + 1, at: place))
    }

    /// The cover at a point of the strip.
    public func book(under x: CGFloat, at place: CGFloat) -> Int? {
        guard x >= 0, x < length else { return nil }
        return (0..<count).last { left(of: $0, at: place) <= x }
    }
}
