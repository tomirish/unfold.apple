import CoreGraphics

/// Covers beside each other as one strip of paper, folded: every panel leans the other way and the edges
/// meet. Where the folds are, in points; the picture is the screen's.
public struct FoldedStrip: Sendable, Equatable {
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

    public let panels: [Panel]
    /// Of a cover.
    public let side: CGFloat
    /// Of the strip: a cover and what the folds hang down.
    public let height: CGFloat
    public var width: CGFloat { panels.reduce(0) { $0 + $1.width } }

    /// All covers at the same width, as long as that makes it.
    public init(count: Int, side: CGFloat) {
        let width = (side * 0.7).rounded(), hang = (side * 0.11).rounded()
        self.side = side
        height = side + hang
        panels = (0..<max(0, count)).map {
            Panel(index: $0, width: width, left: $0.isMultiple(of: 2) ? 0 : hang, right: $0.isMultiple(of: 2) ? hang : 0)
        }
    }
}
