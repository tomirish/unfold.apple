import SwiftUI
import UnfoldKit

/// The app's covers (`CoverShelf`) as the platform's images, from the device's download when there is
/// one. Also tells a cover's colour, for Now Playing's background.
@MainActor
final class CoverStore {
    static let shared = CoverStore()

    private let shelf = CoverShelf()

    /// The cover if it was fetched before.
    func kept(for bookID: String, pixels: Int) -> PlatformImage? { shelf.kept(bookID, pixels: pixels).map(Self.image) }

    /// Nil when there is none to be had, or whoever asked has gone: a cover scrolled past is not fetched.
    func image(for bookID: String, pixels: Int, client: ABSClient, saved: DownloadStore?) async -> PlatformImage? {
        await shelf.cover(bookID, pixels: pixels, file: saved?.coverURL(for: bookID)) { width in
            try await client.cover(of: bookID, width: width)
        }.map(Self.image)
    }

    /// An author's picture, to fill a square of this many pixels.
    func photo(ofAuthor id: String, pixels: Int, client: ABSClient) async -> PlatformImage? {
        await shelf.cover("author \(id)", pixels: pixels, file: nil) { width in
            try await client.photo(ofAuthor: id, width: width)
        }.map(Self.image)
    }

    /// Forgets every cover, for signing out.
    func empty() { shelf.empty() }

    /// The cover's own colour (`CoverTint`). Near black until the cover has been fetched.
    func tint(for bookID: String) -> Color { shelf.tint(of: bookID)?.color ?? Self.unknownTint }

    static let unknownTint = CoverTint.unknown

    static func bucket(_ pixels: Int) -> Int { CoverShelf.bucket(pixels) }

    private static func image(_ picture: CGImage) -> PlatformImage {
        #if canImport(UIKit)
        PlatformImage(cgImage: picture)
        #else
        PlatformImage(cgImage: picture, size: .zero)
        #endif
    }
}
