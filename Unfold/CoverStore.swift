import CoreImage
import SwiftUI
import UnfoldKit

/// Covers, fetched once and kept in memory, from the device's download when there is one. Also
/// works out a cover's colour for Now Playing's background.
@MainActor
final class CoverStore {
    static let shared = CoverStore()

    private let images = NSCache<NSString, PlatformImage>()
    private var data: [String: Data] = [:]
    private var tints: [String: Color] = [:]
    private let context = CIContext(options: [.workingColorSpace: NSNull()])

    /// The cover if it was fetched before.
    func kept(for bookID: String, pixels: Int) -> PlatformImage? { images.object(forKey: Self.key(bookID, pixels)) }

    private static func key(_ bookID: String, _ pixels: Int) -> NSString { "\(bookID)@\(bucket(pixels))" as NSString }

    func image(for bookID: String, pixels: Int, client: ABSClient, saved: DownloadStore?) async -> PlatformImage? {
        let key = Self.key(bookID, pixels)
        if let cached = images.object(forKey: key) { return cached }
        var bytes: Data?
        if let url = saved?.coverURL(for: bookID) { bytes = try? Data(contentsOf: url) }
        if bytes == nil { bytes = try? await client.cover(of: bookID, width: Self.bucket(pixels)) }
        guard let bytes, let image = PlatformImage(data: bytes) else { return nil }
        images.setObject(image, forKey: key)
        data[bookID] = bytes
        return image
    }

    /// Forgets every cover, for signing out.
    func empty() {
        images.removeAllObjects()
        data = [:]
        tints = [:]
    }

    /// The cover's average colour, darkened until white text on it is easy to read. Plum until the
    /// cover has been fetched.
    func tint(for bookID: String) -> Color {
        if let known = tints[bookID] { return known }
        guard let bytes = data[bookID], let input = CIImage(data: bytes),
              let filter = CIFilter(name: "CIAreaAverage",
                                    parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)]),
              let output = filter.outputImage
        else { return Self.plum }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        let (hue, saturation, brightness) = Self.hsb(Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
        let color = Color(hue: hue, saturation: min(saturation, 0.6), brightness: min(brightness, 0.32))
        tints[bookID] = color
        return color
    }

    static let plum = Color(red: 0.11, green: 0.04, blue: 0.14)

    /// Hue, saturation and brightness (0 to 1) of an RGB colour.
    static func hsb(_ red: Double, _ green: Double, _ blue: Double) -> (Double, Double, Double) {
        let high = max(red, green, blue), low = min(red, green, blue), spread = high - low
        guard spread > 0 else { return (0, 0, high) }
        var hue: Double
        switch high {
        case red: hue = (green - blue) / spread
        case green: hue = 2 + (blue - red) / spread
        default: hue = 4 + (red - green) / spread
        }
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, spread / high, high)
    }

    /// Sizes fetched in a few steps, so a list and a big cover don't each fetch every size.
    static func bucket(_ pixels: Int) -> Int {
        [180, 600, 1200].first { $0 >= pixels } ?? 1200
    }
}
