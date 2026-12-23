import CoreGraphics
import Foundation
import ImageIO

/// The covers shown last, as pictures no larger than their place on the screen. A library has thousands
/// of them, so it keeps to a size, asks for a few at a time, and lets go of what nobody waits for any
/// more: a cover that was scrolled past is not fetched.
@MainActor
public final class CoverShelf {
    /// A wall of covers a few screens long, in bytes of picture.
    public nonisolated static let usualRoom = 80_000_000

    private let pictures = NSCache<NSString, CGImage>()
    private var tints: [String: CoverTint] = [:]
    private let turns: Turns
    /// The covers on their way, and how many places wait for each.
    private var underway: [String: Fetch] = [:]
    private var fetches = 0

    private struct Fetch {
        let id: Int
        let task: Task<CGImage?, Never>
        var waiting: Int
    }

    public init(room: Int = usualRoom, atOnce: Int = 6) {
        pictures.totalCostLimit = room
        turns = Turns(atOnce)
    }

    /// The cover if it was fetched before and is still here.
    public func kept(_ bookID: String, pixels: Int) -> CGImage? { pictures.object(forKey: Self.key(bookID, pixels) as NSString) }

    /// The cover to fill a square of this many pixels: from the file when there is one, else from what
    /// `fetch` brings for a width. Nil when there is none to be had, or whoever asked has gone.
    public func cover(_ bookID: String, pixels: Int, file: URL?, fetch: @escaping @Sendable (Int) async throws -> Data) async -> CGImage? {
        if let kept = kept(bookID, pixels: pixels) { return kept }
        if Task.isCancelled { return nil }
        let key = Self.key(bookID, pixels), side = Self.bucket(pixels)
        if underway[key] == nil {
            fetches += 1
            underway[key] = Fetch(id: fetches, task: Task { [turns] in
                guard await turns.take() else { return nil }
                defer { turns.give() }
                return await Self.picture(side: side, file: file, fetch: fetch)
            }, waiting: 0)
        }
        underway[key]?.waiting += 1
        guard let mine = underway[key] else { return nil }
        let picture = await withTaskCancellationHandler { await mine.task.value } onCancel: {
            Task { @MainActor in self.leave(key, mine.id) }
        }
        if underway[key]?.id == mine.id {
            underway[key] = nil
            if let picture { pictures.setObject(picture, forKey: key as NSString, cost: picture.bytesPerRow * picture.height) }
        }
        return picture
    }

    private func leave(_ key: String, _ id: Int) {
        guard let fetch = underway[key], fetch.id == id else { return }
        underway[key]?.waiting -= 1
        guard fetch.waiting <= 1 else { return }
        fetch.task.cancel()
        underway[key] = nil
    }

    /// The cover's own colour, or nil until the cover has been here.
    public func tint(of bookID: String) -> CoverTint? {
        if let known = tints[bookID] { return known }
        let tint = Self.buckets.lazy.compactMap { self.kept(bookID, pixels: $0) }.first.flatMap(CoverTint.init(picture:))
        tints[bookID] = tint
        return tint
    }

    /// Forgets every cover, for signing out.
    public func empty() {
        for fetch in underway.values { fetch.task.cancel() }
        underway = [:]
        pictures.removeAllObjects()
        tints = [:]
    }

    // MARK: Sizes

    private nonisolated static let buckets = [180, 600, 1200]

    /// Sizes come in a few steps, so a list and a big cover don't each fetch every size.
    public nonisolated static func bucket(_ pixels: Int) -> Int { buckets.first { $0 >= pixels } ?? 1200 }

    private static func key(_ bookID: String, _ pixels: Int) -> String { "\(bookID)@\(bucket(pixels))" }

    // MARK: Reading, away from the screen's own work

    private nonisolated static func picture(side: Int, file: URL?, fetch: @Sendable (Int) async throws -> Data) async -> CGImage? {
        if let file, let data = try? Data(contentsOf: file), let picture = fill(side, with: data) { return picture }
        guard !Task.isCancelled, let data = try? await fetch(side), !Task.isCancelled else { return nil }
        return fill(side, with: data)
    }

    /// A picture whose short side is no longer than `side`, so it fills a square and keeps its shape.
    private nonisolated static func fill(_ side: Int, with data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Double, let height = facts[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return nil }
        // Shapes past 3 to 1 are no covers, and would take as much room as they like.
        let long = Double(side) * min(3, max(width, height) / min(width, height))
        return CoverTint.picture(data, pixels: Int(long.rounded(.up)))
    }
}

/// So many at once, the rest in the order they came. One who gives up leaves the line.
@MainActor
private final class Turns {
    private var free: Int
    private var line: [(id: Int, go: CheckedContinuation<Bool, Never>)] = []
    private var count = 0

    init(_ atOnce: Int) { free = atOnce }

    /// False for one who gave up.
    func take() async -> Bool {
        if Task.isCancelled { return false }
        if free > 0 {
            free -= 1
            return true
        }
        count += 1
        let id = count
        return await withTaskCancellationHandler {
            await withCheckedContinuation { line.append((id, $0)) }
        } onCancel: {
            Task { @MainActor in self.leave(id) }
        }
    }

    func give() {
        if line.isEmpty { free += 1 } else { line.removeFirst().go.resume(returning: true) }
    }

    private func leave(_ id: Int) {
        guard let place = line.firstIndex(where: { $0.id == id }) else { return }
        line.remove(at: place).go.resume(returning: false)
    }
}
