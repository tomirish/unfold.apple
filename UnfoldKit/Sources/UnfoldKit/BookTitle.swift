import Foundation

/// A book's title as Unfold shows it: without "(Unabridged)" at its end, which shops add and which says
/// nothing where nearly every book is whole. "(Abridged)" stays. Whatever reads a title, from the server
/// or from a file on the device, reads it as one of these, so no screen has to think of it.
@propertyWrapper
public struct BookTitle: Codable, Sendable, Hashable {
    public let wrappedValue: String

    public init(wrappedValue: String) {
        guard let end = wrappedValue.range(of: #"\s*[(\[]\s*unabridged\s*[)\]]\s*$"#, options: [.regularExpression, .caseInsensitive]),
              end.lowerBound > wrappedValue.startIndex
        else {
            self.wrappedValue = wrappedValue
            return
        }
        self.wrappedValue = String(wrappedValue[..<end.lowerBound])
    }

    public init(from decoder: any Decoder) throws {
        self.init(wrappedValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var one = encoder.singleValueContainer()
        try one.encode(wrappedValue)
    }
}
