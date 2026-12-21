import Foundation

/// Why a typed server address was refused.
public enum AddressError: Error, Equatable, Sendable {
    case empty
    case invalid
    case unsupportedScheme
    case plainHTTPOnInternet
}

/// An Audiobookshelf server's address, as the person typed it, made safe to use.
///
/// No scheme means https. Plain http is allowed only for names on the home network
/// (localhost, `.local`, a bare name, a private IP), which is all `NSAllowsLocalNetworking`
/// permits. A path is kept, because Audiobookshelf can run under a base path.
public struct ServerAddress: Codable, Hashable, Sendable {
    public let url: URL

    public var isEncrypted: Bool { url.scheme == "https" }
    public var host: String { url.host() ?? "" }

    public init(parsing text: String) throws(AddressError) {
        var typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { throw .empty }
        if !typed.contains("://") { typed = "https://" + typed }
        guard var parts = URLComponents(string: typed),
              let scheme = parts.scheme?.lowercased(),
              let host = parts.host, !host.isEmpty
        else { throw .invalid }
        guard scheme == "https" || scheme == "http" else { throw .unsupportedScheme }
        if scheme == "http", !Self.isLocal(host) { throw .plainHTTPOnInternet }
        parts.scheme = scheme
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        if !parts.path.hasSuffix("/") { parts.path += "/" }
        guard let url = parts.url else { throw .invalid }
        self.url = url
    }

    /// The URL of `path` (no leading slash) on this server, with an optional query.
    public func endpoint(_ path: String, query: [URLQueryItem] = []) -> URL {
        let joined = url.appending(path: path)
        guard !query.isEmpty, var parts = URLComponents(url: joined, resolvingAgainstBaseURL: false) else {
            return joined
        }
        parts.queryItems = query
        return parts.url ?? joined
    }

    /// True for names that can only be on the home network.
    public static func isLocal(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") { return true }
        if host.contains(":") { return isLocalIPv6(host) }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        if octets.count == 4, octets.allSatisfy({ $0 != nil && (0...255).contains($0!) }) {
            let a = octets[0]!, b = octets[1]!
            switch a {
            case 10, 127: return true
            case 172: return (16...31).contains(b)
            case 192: return b == 168
            case 169: return b == 254
            case 100: return (64...127).contains(b)
            default: return false
            }
        }
        return !host.contains(".")
    }

    private static func isLocalIPv6(_ host: String) -> Bool {
        if host == "::1" { return true }
        let first = host.split(separator: ":").first.map(String.init) ?? ""
        guard let word = UInt16(first, radix: 16) else { return false }
        return word & 0xFFC0 == 0xFE80 || word & 0xFE00 == 0xFC00
    }
}

extension AddressError {
    /// Plain words for the sign-in screen.
    public var message: String {
        switch self {
        case .empty: "Enter your server's address."
        case .invalid: "That isn't a web address."
        case .unsupportedScheme: "Use an address that starts with https://."
        case .plainHTTPOnInternet: "Use https for a server on the internet."
        }
    }
}
