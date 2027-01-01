import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// The listener's own photo in Settings. Audiobookshelf has no place for one, so it is chosen on this
/// device, kept small in the app's own folder for this account alone, and never sent anywhere.
@MainActor
@Observable
public final class ProfilePhoto {
    /// As wide and as high as it is kept, in pixels.
    nonisolated static let side = 512

    public private(set) var picture: CGImage?
    /// Why the photo chosen last isn't there, in words for the screen.
    public var problem: String?

    let file: URL
    /// Whatever was asked for last counts: a photo that was slow to come never replaces it.
    private(set) var asked = 0
    private var writing: Task<Bool, Never>?

    public init(account: Account, store: DownloadStore) {
        file = store.photoURL(of: account)
    }

    /// The photo chosen before, if there is one.
    public func load() async {
        let file = file, mine = asked
        let kept = await Task.detached { (try? Data(contentsOf: file)).flatMap { CoverTint.picture($0, pixels: Self.side) } }.value
        if mine == asked { picture = kept }
    }

    /// Takes a new photo from what `read` brings. One that can't be read leaves the old one.
    public func choose(_ read: () async throws -> Data?) async {
        asked += 1
        let mine = asked
        problem = nil
        let data = try? await read()
        let small = await Task.detached { data.flatMap(Small.init(photo:)) }.value
        guard mine == asked else { return }
        guard let small else {
            problem = "AudioLibrary can't read that photo. Try another one."
            return
        }
        let file = file
        let isSaved = await inTurn {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try small.jpeg.write(to: file, options: .atomic)
        }
        guard mine == asked else { return }
        if isSaved { picture = small.picture } else { problem = "The photo couldn't be saved on this device." }
    }

    public func remove() async {
        asked += 1
        picture = nil
        problem = nil
        let file = file
        _ = await inTurn { try FileManager.default.removeItem(at: file) }
    }

    /// Away from the screen's own work, one after another in the order they were asked for.
    private func inTurn(_ work: @escaping @Sendable () throws -> Void) async -> Bool {
        let before = writing
        let task = Task.detached {
            _ = await before?.value
            return (try? work()) != nil
        }
        writing = task
        return await task.value
    }

    /// The middle of a photo as a small square, drawn anew: nothing of where, when or with what it was
    /// taken comes along.
    struct Small: Sendable {
        let picture: CGImage
        let jpeg: Data

        /// Nil when the data is no picture.
        init?(photo: Data) {
            guard let source = CGImageSourceCreateWithData(photo as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = facts[kCGImagePropertyPixelWidth] as? Double, let height = facts[kCGImagePropertyPixelHeight] as? Double,
                  width > 0, height > 0 else { return nil }
            // The short side fills the square. A panorama past 4 to 1 would take as much room as it likes.
            let long = Double(ProfilePhoto.side) * min(4, max(width, height) / min(width, height))
            guard let read = CoverTint.picture(photo, pixels: Int(long.rounded(.up))) else { return nil }
            let side = min(ProfilePhoto.side, read.width, read.height)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.draw(read, in: CGRect(x: (side - read.width) / 2, y: (side - read.height) / 2, width: read.width, height: read.height))
            let data = NSMutableData()
            guard let picture = context.makeImage(),
                  let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(file, picture, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(file) else { return nil }
            self.picture = picture
            jpeg = data as Data
        }
    }
}

extension DownloadStore {
    /// Beside the books, and out of backups with them. The dot keeps it apart from the book folders.
    /// The same person on another server is someone else.
    func photoURL(of account: Account) -> URL {
        let name = SHA256.hash(data: Data("\(account.server.url.absoluteString)\n\(account.userID)".utf8))
        return root.appending(path: ".photos", directoryHint: .isDirectory)
            .appending(path: name.map { String(format: "%02x", $0) }.joined() + ".jpg")
    }
}
