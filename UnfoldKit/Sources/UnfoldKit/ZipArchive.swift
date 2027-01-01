import Compression
import Foundation

/// A zip file that is read one entry at a time, and never unpacked onto the device. Whoever made the file is not known, so
/// what it says about itself is checked before anything is read.
public struct ZipArchive: Sendable {
    public enum Problem: Error, Equatable { case damaged, tooLarge, noSuchEntry, encrypted }

    /// What a file may have in it. No book comes near these.
    struct Limits: Sendable {
        var entries = 20_000
        var entry = 100_000_000
        var total = 2_000_000_000
        /// How many times its size an entry may grow to, where that is more than a megabyte.
        var growth = 200
    }

    private struct Entry {
        let place: Int
        let packed: Int
        let size: Int
        let isDeflated: Bool
        let isEncrypted: Bool
    }

    private let data: Data
    private let entries: [String: Entry]

    public init(url: URL) throws { try self.init(Data(contentsOf: url, options: .alwaysMapped)) }

    init(_ data: Data, limits: Limits = Limits()) throws {
        self.data = data
        let (count, start, length) = try Self.directory(of: data)
        guard count <= limits.entries else { throw Problem.tooLarge }
        var entries: [String: Entry] = [:], total = 0, at = start
        for _ in 0..<count {
            guard at + 46 <= start + length, data.number(at, 4) == 0x0201_4B50 else { throw Problem.damaged }
            let flags = data.number(at + 8, 2), method = data.number(at + 10, 2)
            let packed = data.number(at + 20, 4), size = data.number(at + 24, 4)
            let nameLength = data.number(at + 28, 2), rest = data.number(at + 30, 2) + data.number(at + 32, 2)
            guard at + 46 + nameLength + rest <= start + length else { throw Problem.damaged }
            let name = String(bytes: data.part(at + 46, nameLength), encoding: .utf8)
            let place = data.number(at + 42, 4)
            at += 46 + nameLength + rest
            total += size
            guard size <= limits.entry, total <= limits.total, size <= 1_000_000 || size / max(packed, 1) <= limits.growth else { throw Problem.tooLarge }
            // A name that leads elsewhere is no part of a book, and of two with one name the first counts.
            guard let name, Self.isPlain(name), method == 0 || method == 8, entries[name] == nil else { continue }
            entries[name] = Entry(place: place, packed: packed, size: size, isDeflated: method == 8, isEncrypted: flags & 1 != 0)
        }
        self.entries = entries
    }

    public func has(_ name: String) -> Bool { entries[name] != nil }

    /// Its size once read. 0 when it isn't there.
    public func size(of name: String) -> Int { entries[name]?.size ?? 0 }

    public func read(_ name: String) throws -> Data {
        guard let entry = entries[name] else { throw Problem.noSuchEntry }
        guard !entry.isEncrypted else { throw Problem.encrypted }
        // The name and the extra field stand here a second time, and their lengths may differ.
        guard entry.place + 30 <= data.count, data.number(entry.place, 4) == 0x0403_4B50 else { throw Problem.damaged }
        let start = entry.place + 30 + data.number(entry.place + 26, 2) + data.number(entry.place + 28, 2)
        guard start + entry.packed <= data.count else { throw Problem.damaged }
        let packed = data.part(start, entry.packed)
        if entry.isDeflated { return try Self.inflate(packed, to: entry.size) }
        guard entry.packed == entry.size else { throw Problem.damaged }
        return Data(packed)
    }

    /// Inside the archive and nowhere else. A folder has no content.
    private static func isPlain(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("/"), !name.hasSuffix("/"), !name.contains("\\") else { return false }
        guard !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return false }
        return !name.split(separator: "/", omittingEmptySubsequences: false).contains { $0 == ".." || $0 == "." || $0.isEmpty }
    }

    /// The list of the entries stands at the end, before a comment of at most 65,535 bytes.
    private static func directory(of data: Data) throws -> (count: Int, start: Int, length: Int) {
        var at = data.count - 22
        let last = max(0, at - 65_535)
        while at >= last {
            if data.number(at, 4) == 0x0605_4B50, at + 22 + data.number(at + 20, 2) <= data.count {
                let count = data.number(at + 10, 2), length = data.number(at + 12, 4), start = data.number(at + 16, 4)
                // One in several parts or of more than 4 GB is no book.
                guard data.number(at + 8, 2) == count, start + length <= at else { throw Problem.damaged }
                return (count, start, length)
            }
            at -= 1
        }
        throw Problem.damaged
    }

    /// Stops at the size that was named: an entry that lies about it is damaged, not large.
    private static func inflate(_ packed: Data, to size: Int) throws -> Data {
        // One byte more, or an entry that goes on would look complete.
        var out = Data(count: size + 1)
        let written = out.withUnsafeMutableBytes { to in
            packed.withUnsafeBytes { from in
                guard let source = from.bindMemory(to: UInt8.self).baseAddress, let target = to.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(target, size + 1, source, packed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw Problem.damaged }
        out.removeLast()
        return out
    }
}

private extension Data {
    func part(_ at: Int, _ length: Int) -> Data { self[(startIndex + at)..<(startIndex + at + length)] }

    /// A whole number of 2 or 4 bytes, the lowest first. 0 beyond the end.
    func number(_ at: Int, _ bytes: Int) -> Int {
        guard at >= 0, at + bytes <= count else { return 0 }
        return (0..<bytes).reduce(0) { $0 | Int(self[startIndex + at + $1]) << (8 * $1) }
    }
}
