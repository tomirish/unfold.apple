import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import UnfoldKit

/// Stripes of three colours along the long side, with a place and a camera written in it as a phone does.
private func photo(_ width: Int, _ height: Int, turned: Int = 1) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    for (place, red) in [0.0, 1, 0].enumerated() {
        context.setFillColor(CGColor(srgbRed: red, green: 0, blue: 1 - red, alpha: 1))
        context.fill(CGRect(x: place * width / 3, y: 0, width: width / 3 + 1, height: height))
    }
    let data = NSMutableData()
    let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, context.makeImage()!, [
        kCGImagePropertyOrientation: turned,
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 1.0, kCGImagePropertyGPSLatitudeRef: "N"],
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Example Camera"],
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:01:01 10:00:00"],
    ] as CFDictionary)
    CGImageDestinationFinalize(file)
    return data as Data
}

/// Everything written in a picture beside the picture.
private func facts(_ data: Data) throws -> [CFString: Any] {
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
}

@MainActor
struct ProfilePhotoTests {
    private let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold photo \(UUID().uuidString)"))
    private func account(_ id: String = "u1", on host: String = "books.example.com") -> Account {
        Account(server: try! ServerAddress(parsing: host), userID: id)
    }
    private func isKept(_ photo: ProfilePhoto) -> Bool { FileManager.default.fileExists(atPath: photo.file.path(percentEncoded: false)) }

    @Test func aPhotoIsKeptForTheNextStart() async {
        let first = ProfilePhoto(account: account(), store: store)
        await first.load()
        #expect(first.picture == nil && first.problem == nil)
        await first.choose { photo(3000, 2000) }
        #expect(first.picture?.width == 512 && first.picture?.height == 512 && first.problem == nil)
        let next = ProfilePhoto(account: account(), store: store)
        await next.load()
        #expect(next.picture?.width == 512 && next.picture?.height == 512)
    }

    /// The place, the camera and the day stay behind.
    @Test func whatIsKeptIsSmallAndSaysNothingElse() async throws {
        let sent = photo(3000, 2000)
        let before = try facts(sent)
        #expect(before[kCGImagePropertyGPSDictionary] != nil && before[kCGImagePropertyTIFFDictionary] != nil)
        let mine = ProfilePhoto(account: account(), store: store)
        await mine.choose { sent }
        let kept = try Data(contentsOf: mine.file), after = try facts(kept)
        #expect(after[kCGImagePropertyGPSDictionary] == nil)
        #expect((after[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] == nil)
        #expect((after[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect(kept.range(of: Data("Example Camera".utf8)) == nil && kept.count < 200_000)
    }

    /// Lying, upright, turned by the camera, smaller than the circle, and a panorama.
    @Test(arguments: [(3000, 2000, 1, 512), (2000, 3000, 1, 512), (3000, 2000, 6, 512), (300, 200, 1, 200), (9000, 500, 1, 113)])
    func theMiddleFillsTheSquare(width: Int, height: Int, turned: Int, side: Int) throws {
        let small = try #require(ProfilePhoto.Small(photo: photo(width, height, turned: turned)))
        #expect(small.picture.width == small.picture.height && abs(small.picture.width - side) <= 1, "\(small.picture.width)")
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let middle = try #require(small.picture.cropping(to: CGRect(x: small.picture.width / 2, y: small.picture.height / 2, width: 1, height: 1)))
        context.draw(middle, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        #expect(pixel[0] > 200 && pixel[2] < 60, "\(pixel[0]) \(pixel[2])")
    }

    @Test func aRemovedPhotoIsGone() async {
        let mine = ProfilePhoto(account: account(), store: store)
        await mine.choose { photo(600, 600) }
        #expect(isKept(mine))
        await mine.remove()
        #expect(mine.picture == nil && !isKept(mine))
        let next = ProfilePhoto(account: account(), store: store)
        await next.load()
        #expect(next.picture == nil)
    }

    @Test func aFileThatIsNoPhotoLeavesTheOldOne() async {
        let mine = ProfilePhoto(account: account(), store: store)
        await mine.choose { photo(600, 600) }
        let before = mine.picture
        for odd in [Data("no picture".utf8), Data(), photo(600, 600).prefix(40)] {
            await mine.choose { odd }
            #expect(mine.picture === before && mine.problem?.contains("can't read") == true)
        }
        await mine.choose { throw CocoaError(.fileReadUnknown) }
        #expect(mine.picture === before && mine.problem != nil && isKept(mine))
        await mine.choose { nil }
        #expect(mine.problem != nil)
        await mine.choose { photo(600, 600) }
        #expect(mine.problem == nil && mine.picture !== before)
    }

    @Test func aFullDeviceSaysSoAndKeepsTheOldOne() async throws {
        // A file where the folder should be: nothing can be written.
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        let mine = ProfilePhoto(account: account(), store: store)
        try Data().write(to: store.root.appending(path: ".photos"))
        await mine.choose { photo(600, 600) }
        #expect(mine.picture == nil && mine.problem?.contains("couldn't be saved") == true)
    }

    /// The same id on another server is another person.
    @Test func eachAccountHasItsOwn() async {
        let mine = ProfilePhoto(account: account(), store: store)
        await mine.choose { photo(600, 600) }
        for other in [account("u2"), account(on: "other.example.com")] {
            let theirs = ProfilePhoto(account: other, store: store)
            await theirs.load()
            #expect(theirs.picture == nil)
            await theirs.choose { photo(600, 600) }
            await theirs.remove()
        }
        #expect(isKept(mine))
    }

    /// A photo on its way from iCloud when it was removed, or when the account was signed out.
    @Test func aPhotoThatComesTooLateIsLeftOut() async {
        let mine = ProfilePhoto(account: account(), store: store)
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        async let slow: Void = mine.choose {
            for await _ in gate { break }
            return photo(600, 600)
        }
        while mine.asked == 0 { await Task.yield() }
        await mine.remove()
        open.yield()
        await slow
        #expect(mine.picture == nil && mine.problem == nil && !isKept(mine))
    }

    /// Signing in as someone else clears what is on the device, the photo with it.
    @Test func someoneElseOnThisDeviceClearsIt() async {
        store.claim(for: "u1")
        let mine = ProfilePhoto(account: account(), store: store)
        await mine.choose { photo(600, 600) }
        store.claim(for: "u1")
        #expect(isKept(mine))
        store.claim(for: "u2")
        #expect(!isKept(mine))
    }
}
