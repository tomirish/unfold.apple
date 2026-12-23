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

    /// The cover's own colour (`CoverTint`). Plum until the cover has been fetched.
    func tint(for bookID: String) -> Color {
        if let known = tints[bookID] { return known }
        guard let color = data[bookID].flatMap(CoverTint.init(cover:))?.color else { return Self.plum }
        tints[bookID] = color
        return color
    }

    static let plum = CoverTint.plum

    /// Sizes fetched in a few steps, so a list and a big cover don't each fetch every size.
    static func bucket(_ pixels: Int) -> Int {
        [180, 600, 1200].first { $0 >= pixels } ?? 1200
    }
}
