import CoreImage
import UIKit
import UnfoldKit

/// Covers, fetched once and kept in memory, from the phone's download when there is one. Also
/// works out a cover's colour for Now Playing's background.
@MainActor
final class CoverStore {
    static let shared = CoverStore()

    private let images = NSCache<NSString, UIImage>()
    private var tints: [String: UIColor] = [:]
    private let context = CIContext(options: [.workingColorSpace: NSNull()])

    func image(for bookID: String, pixels: Int, client: ABSClient, saved: DownloadStore?) async -> UIImage? {
        let key = "\(bookID)@\(Self.bucket(pixels))" as NSString
        if let cached = images.object(forKey: key) { return cached }
        var image: UIImage?
        if let url = saved?.coverURL(for: bookID), let data = try? Data(contentsOf: url) {
            image = UIImage(data: data)
        }
        if image == nil, let data = try? await client.cover(of: bookID, width: Self.bucket(pixels)) {
            image = UIImage(data: data)
        }
        if let image { images.setObject(image, forKey: key) }
        return image
    }

    /// The cover's average colour, darkened until white text on it is easy to read.
    func tint(of image: UIImage, bookID: String) -> UIColor {
        if let known = tints[bookID] { return known }
        var color = UIColor(red: 0.11, green: 0.04, blue: 0.14, alpha: 1)
        if let input = CIImage(image: image),
           let filter = CIFilter(name: "CIAreaAverage",
                                 parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)]),
           let output = filter.outputImage {
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: nil)
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
            UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
                .getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            color = UIColor(hue: hue, saturation: min(saturation, 0.6), brightness: min(brightness, 0.32), alpha: 1)
        }
        tints[bookID] = color
        return color
    }

    /// Sizes fetched in a few steps, so a list and a big cover don't each fetch every size.
    static func bucket(_ pixels: Int) -> Int {
        [180, 600, 1200].first { $0 >= pixels } ?? 1200
    }
}
