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
    case untrustedCertificate
    /// The server answered with a redirect to another address, which Unfold does not follow.
    case redirected(String)
    case server(Int)

    /// Plain words for the screen.
    public var message: String {
        switch self {
        case .notAudiobookshelf: "That isn't an Audiobookshelf server."
        case .serverTooOld(let version):
            "This server runs Audiobookshelf \(version). AudioLibrary needs \(ServerStatus.minimumVersion) or later."
        case .noPasswordSignIn: "This server doesn't allow signing in with a password."
        case .wrongPassword: "Wrong username or password."
        case .tooManyTries: "Too many tries. Wait a few minutes."
        case .signedOut: "Your server wants you to sign in again."
        case .offline: "Can't reach the server. Check your connection."
        case .untrustedCertificate: "This server's certificate isn't trusted by this device."
        case .redirected(let address): "This server sends you to \(address). Use that address."
        case .server(403): "This account isn't allowed to do that."
        case .server(404): "Your server doesn't have this."
        case .server: "The server had a problem."
        }
    }
}
