import ImageIO
import SwiftUI

/// A cover's average colour, darkened until white text on it is easy to read: the background of Now
/// Playing and of the widgets.
public struct CoverTint: Equatable, Sendable {
    public let hue: Double
    public let saturation: Double
    public let brightness: Double

    /// Unfold's own, where there is no cover.
    public static let unknown = Color(red: 0.11, green: 0.11, blue: 0.12)

    public var color: Color { Color(hue: hue, saturation: saturation, brightness: brightness) }

    /// From an RGB colour, each part 0 to 1.
    public init(red: Double, green: Double, blue: Double) {
        let high = max(red, green, blue), spread = high - min(red, green, blue)
        var hue = 0.0
        if spread > 0 {
            switch high {
            case red: hue = (green - blue) / spread
            case green: hue = 2 + (blue - red) / spread
            default: hue = 4 + (red - green) / spread
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        self.hue = hue
        saturation = high > 0 ? min(spread / high, 0.6) : 0
        brightness = min(high, 0.32)
    }

    /// Nil when the data is no picture.
    public init?(cover: Data) {
        guard let picture = CoverTint.picture(cover, pixels: 64) else { return nil }
        self.init(picture: picture)
    }

    /// Core Graphics alone: Core Image would take a good part of a widget's memory.
    init?(picture: CGImage) {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let drawn = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        func mean(_ part: Int) -> Double {
            Double(stride(from: part, to: side * side * 4, by: 4).reduce(0) { $0 + Int(drawn[$1]) }) / Double(side * side * 255)
        }
        self.init(red: mean(0), green: mean(1), blue: mean(2))
    }

    /// A picture no larger than this on its long side, without ever holding the whole of a big one.
    public static func picture(_ data: Data, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }
}
