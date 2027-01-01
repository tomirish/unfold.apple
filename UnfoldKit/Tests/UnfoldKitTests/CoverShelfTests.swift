import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import UnfoldKit

/// A plain picture of one colour, as the server sends a cover.
private func picture(_ width: Int, _ height: Int, red: Double = 0.8) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: red, green: 0.1, blue: 0.1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, context.makeImage()!, nil)
    CGImageDestinationFinalize(file)
    return data as Data
}

/// Where covers come from: it counts, and holds them back until told.
private actor CoverSource {
    private(set) var asked = 0
    private(set) var most = 0
    private var now = 0
    private var isOpen: Bool
    private let data: Data

    init(_ data: Data, isOpen: Bool = true) {
        self.data = data
        self.isOpen = isOpen
    }

    func open() { isOpen = true }

    func cover() async throws -> Data {
        asked += 1
        now += 1
        most = max(most, now)
        defer { now -= 1 }
        while !isOpen { try await Task.sleep(for: .milliseconds(1)) }
        try Task.checkCancellation()
        return data
    }
}

@MainActor
struct CoverShelfTests {
    private func ask(_ shelf: CoverShelf, _ id: String, _ source: CoverSource, pixels: Int = 180, file: URL? = nil) async -> CGImage? {
        await shelf.cover(id, pixels: pixels, file: file) { _ in try await source.cover() }
    }

    /// 3000 covers up and down: what is kept stays within its room. All of them would be 390 MB.
    @Test func aWallOfCoversKeepsToItsRoom() async {
        let source = CoverSource(picture(180, 180)), shelf = CoverShelf(room: 10_000_000)
        for lap in 0..<4 {
            for step in stride(from: 0, to: 3000, by: 50) {
                await withTaskGroup(of: Void.self) { group in
                    for place in step..<(step + 50) {
                        let id = "\(lap.isMultiple(of: 2) ? place : 2999 - place)"
                        group.addTask { _ = await ask(shelf, id, source) }
                    }
                }
            }
        }
        let kept = (0..<3000).compactMap { shelf.kept("\($0)", pixels: 180) }
        #expect(!kept.isEmpty && kept.reduce(0) { $0 + $1.bytesPerRow * $1.height } <= 10_000_000)
    }

    /// Flicked past, a cover is not asked for. The few that were on their way are all that is lost.
    @Test func whatWasScrolledPastIsNotFetched() async {
        let source = CoverSource(picture(60, 60), isOpen: false), shelf = CoverShelf()
        let passed = (0..<500).map { place in Task { await ask(shelf, "\(place)", source) } }
        while await source.asked < 6 { await Task.yield() }
        for task in passed { task.cancel() }
        let seen = (500..<512).map { place in Task { await ask(shelf, "\(place)", source) } }
        for task in passed { #expect(await task.value == nil) }
        await source.open()
        for task in seen { #expect(await task.value != nil) }
        #expect(await source.asked == 18)
        #expect(await source.most == 6)
    }

    @Test func oneCoverInTwoPlacesIsFetchedOnce() async {
        let source = CoverSource(picture(60, 60), isOpen: false), shelf = CoverShelf()
        let first = Task { await ask(shelf, "a", source) }, second = Task { await ask(shelf, "a", source) }
        while await source.asked < 1 { await Task.yield() }
        // One of the two goes; the other still gets it.
        first.cancel()
        for _ in 0..<20 { await Task.yield() }
        await source.open()
        #expect(await second.value != nil)
        #expect(await ask(shelf, "a", source) != nil)
        #expect(await source.asked == 1)
    }

    @Test func aCoverAskedForAgainAfterItWasLeftComes() async {
        let source = CoverSource(picture(60, 60), isOpen: false), shelf = CoverShelf()
        let first = Task { await ask(shelf, "a", source) }
        while await source.asked < 1 { await Task.yield() }
        first.cancel()
        _ = await first.value
        await source.open()
        #expect(await ask(shelf, "a", source) != nil)
    }

    /// A downloaded cover is larger than a row needs, and a tall one still fills its square.
    @Test func picturesAreNoLargerThanTheirPlace() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "Unfold cover \(UUID().uuidString).jpg")
        try picture(600, 900).write(to: file)
        let source = CoverSource(Data()), shelf = CoverShelf()
        let found = try #require(await ask(shelf, "a", source, pixels: 100, file: file))
        #expect(found.width == 180 && found.height == 270)
        #expect(await source.asked == 0)
        #expect(shelf.kept("a", pixels: 150) != nil && shelf.kept("a", pixels: 600) == nil)
    }

    @Test func aFileThatIsNoPictureIsFetched() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "Unfold cover \(UUID().uuidString).jpg")
        try Data("no".utf8).write(to: file)
        let source = CoverSource(picture(60, 60)), shelf = CoverShelf()
        #expect(await ask(shelf, "a", source, file: file) != nil)
    }

    @Test func theColourComesFromThePictureAndEmptyForgets() async {
        let source = CoverSource(picture(60, 60)), shelf = CoverShelf()
        #expect(shelf.tint(of: "a") == nil)
        _ = await ask(shelf, "a", source)
        let tint = shelf.tint(of: "a")
        #expect(tint != nil && (tint!.hue < 0.05 || tint!.hue > 0.95))
        shelf.empty()
        #expect(shelf.kept("a", pixels: 180) == nil && shelf.tint(of: "a") == nil)
    }
}

@MainActor
struct BookLayoutTests {
    @Test func everyBookStartsAsACoverOnTheMacAlone() {
        #expect(BookLayouts.Screen.books.usual(onMac: true) == .grid && BookLayouts.Screen.books.usual(onMac: false) == .list)
        for screen in BookLayouts.Screen.allCases where screen != .books { #expect(screen.usual(onMac: true) == screen.usual(onMac: false)) }
    }

    @Test func eachScreenRemembersItsOwn() {
        let defaults = MemoryDefaults()
        let layouts = BookLayouts(defaults: defaults)
        #expect(layouts[.downloads] == .list && layouts[.series] == .grid)
        layouts[.series] = .list
        layouts[.books] = .grid
        let again = BookLayouts(defaults: defaults)
        #expect(again[.series] == .list && again[.books] == .grid && again[.authors] == .grid && again[.downloads] == .list)
    }
}
