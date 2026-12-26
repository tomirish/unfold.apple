import Foundation

/// A book that did not play, and why.
public struct PlayFailure: Equatable, Sendable {
    public let bookID: String
    public let reason: String
    /// The same book may fail again in the same way.
    private let id = UUID()

    static let cannotPlay = "Couldn't play this book."

    init(bookID: String, reason: String) {
        self.bookID = bookID
        self.reason = reason
    }

    init(bookID: String, error: any Error) {
        self.init(bookID: bookID, reason: error as? ABSError == .offline ? "No connection. Downloaded books play without one." : Self.cannotPlay)
    }

    /// With the book's name, for where the screen is about another one.
    public func told(of title: String?) -> String {
        guard let title, !title.isEmpty else { return reason }
        return "Couldn't play “\(title)”." + (reason == Self.cannotPlay ? "" : " " + reason)
    }
}
