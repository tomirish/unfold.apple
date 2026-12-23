import SwiftUI

/// Unfold's mark in one colour: the open book of the app icon, with the sound cut out of its pages.
struct Mark: Shape {
    /// The bars' left edge, top and height, in the icon's own points.
    private static let bars: [(x: Double, y: Double, height: Double)] = [
        (303, 464, 96), (350, 424, 176), (397, 448, 128), (444, 386, 252),
        (568, 356, 312), (615, 414, 196), (662, 380, 264), (709, 442, 140),
    ]

    func path(in rect: CGRect) -> Path {
        var pages = Path()
        pages.addLines([CGPoint(x: 228, y: 278), CGPoint(x: 500, y: 320), CGPoint(x: 500, y: 708), CGPoint(x: 228, y: 746)])
        pages.closeSubpath()
        pages.addLines([CGPoint(x: 796, y: 278), CGPoint(x: 524, y: 320), CGPoint(x: 524, y: 708), CGPoint(x: 796, y: 746)])
        pages.closeSubpath()
        var sound = Path()
        for bar in Self.bars {
            sound.addRoundedRect(in: CGRect(x: bar.x, y: bar.y, width: 28, height: bar.height), cornerSize: CGSize(width: 14, height: 14))
        }
        let scale = min(rect.width / 568, rect.height / 468)
        return pages.subtracting(sound).applying(
            CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: scale, y: scale).translatedBy(x: -512, y: -512))
    }
}
