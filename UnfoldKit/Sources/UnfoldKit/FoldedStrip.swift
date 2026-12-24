import CoreGraphics

/// Covers beside each other as one strip of paper, folded: every panel leans the other way and the edges
/// meet. Where the folds are, in points; the picture is the screen's.
public struct FoldedStrip: Sendable, Equatable {
    public struct Panel: Sendable, Equatable {
        /// The place of its cover among all of them.
        public let index: Int
        public let width: CGFloat
        /// How far each edge hangs below the top of the strip. Both are 0 for the one that lies open.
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

    // MARK: Even

    /// All covers at the same width, as long as that makes it.
    public init(count: Int, side: CGFloat) {
        let width = (side * 0.7).rounded(), hang = (side * 0.11).rounded()
        self.side = side
        height = side + hang
        panels = (0..<max(0, count)).map {
            Panel(index: $0, width: width, left: $0.isMultiple(of: 2) ? 0 : hang, right: $0.isMultiple(of: 2) ? hang : 0)
        }
    }

    // MARK: Open at one

    /// The open cover's side on a page this wide.
    public static func openSide(in width: CGFloat) -> CGFloat { min(max(0, width) * 0.4, 220).rounded() }
    private static func openHang(_ side: CGFloat) -> CGFloat { (side * 0.06).rounded() }
    public static func openHeight(in width: CGFloat) -> CGFloat { openSide(in: width) + openHang(openSide(in: width)) }

    /// The width of a folded panel as a share of the cover's side: what was heard is folded further.
    private static let before: CGFloat = 0.2, after: CGFloat = 0.31
    /// How far those widths give way to fill the page.
    private static let least: CGFloat = 0.7, most: CGFloat = 1.4

    /// The cover at `open` flat and whole, the ones before it folded on its left and the ones after it on
    /// its right. Where they don't all fit, the nearest are there.
    public init(count: Int, open: Int, width: CGFloat) {
        let side = Self.openSide(in: width), hang = Self.openHang(side)
        self.side = side
        height = side + hang
        guard side > 0, (0..<count).contains(open) else {
            panels = []
            return
        }
        // One more on the right, one more on the left, as long as there is room.
        var left = 0, right = 0
        func folded(_ left: Int, _ right: Int) -> CGFloat { side * (CGFloat(left) * Self.before + CGFloat(right) * Self.after) }
        func fits(_ left: Int, _ right: Int) -> Bool { folded(left, right) * Self.least <= width - side }
        while true {
            let was = (left, right)
            if open + right + 1 < count, fits(left, right + 1) { right += 1 }
            if left < open, fits(left + 1, right) { left += 1 }
            if was == (left, right) { break }
        }
        let usual = folded(left, right)
        let stretch = usual > 0 ? min((width - side) / usual, Self.most) : 1

        // Folds on whole points: no seam of the page shows between two panels.
        var edge: CGFloat = 0, exact: CGFloat = 0
        panels = (open - left...open + right).map { index in
            exact += index == open ? side : side * stretch * (index < open ? Self.before : Self.after)
            let width = exact.rounded() - edge
            edge = exact.rounded()
            // Counted from the open one, which stands a little in front of what is to come.
            let away = abs(index - open), fallsLeft = !away.isMultiple(of: 2)
            return Panel(index: index, width: width, left: fallsLeft ? hang : 0, right: away == 0 || fallsLeft ? 0 : hang)
        }
    }
}
