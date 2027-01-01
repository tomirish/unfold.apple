import Foundation

/// A number from the server or from a file on the device, no larger than one that can be true. The app counts and shows
/// with these, and Swift stops a program at a number too large for its kind.
struct Bounded<Number: Decodable & SignedNumeric & Comparable>: Decodable {
    /// In milliseconds since 1970 the year 2286, in bytes ten terabytes. Hundreds of thousands of them still add up.
    static var most: Number { 10_000_000_000_000 }
    let value: Number

    init(from decoder: any Decoder) throws {
        value = min(max(try decoder.singleValueContainer().decode(Number.self), -Self.most), Self.most)
    }
}

/// In this module these stand before the library's own, also where Swift writes the decoding itself: every field with a
/// number is read through them.
extension KeyedDecodingContainer {
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try decode(Bounded<Double>.self, forKey: key).value }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try decode(Bounded<Int>.self, forKey: key).value }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try decode(Bounded<Int64>.self, forKey: key).value }

    func decodeIfPresent(_ type: Double.Type, forKey key: Key) throws -> Double? { try decodeIfPresent(Bounded<Double>.self, forKey: key)?.value }
    func decodeIfPresent(_ type: Int.Type, forKey key: Key) throws -> Int? { try decodeIfPresent(Bounded<Int>.self, forKey: key)?.value }
    func decodeIfPresent(_ type: Int64.Type, forKey key: Key) throws -> Int64? { try decodeIfPresent(Bounded<Int64>.self, forKey: key)?.value }
}
