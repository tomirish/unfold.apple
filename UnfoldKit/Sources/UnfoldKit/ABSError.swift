import Foundation

/// Everything that can go wrong talking to Audiobookshelf, in the terms the app shows.
public enum ABSError: Error, Equatable, Sendable {
    case notAudiobookshelf
    case serverTooOld(String)
    case noPasswordSignIn
    case wrongPassword
    case tooManyTries
    case signedOut
    case offline
    case server(Int)

    /// Plain words for the screen.
    public var message: String {
        switch self {
        case .notAudiobookshelf: "That isn't an Audiobookshelf server."
        case .serverTooOld(let version):
            "This server runs Audiobookshelf \(version). Unfold needs \(ServerStatus.minimumVersion) or later."
        case .noPasswordSignIn: "This server doesn't allow signing in with a password."
        case .wrongPassword: "Wrong username or password."
        case .tooManyTries: "Too many tries. Wait a few minutes."
        case .signedOut: "You were signed out. Sign in again."
        case .offline: "Can't reach the server. Check your connection."
        case .server(let code): "The server had a problem (\(code))."
        }
    }
}
