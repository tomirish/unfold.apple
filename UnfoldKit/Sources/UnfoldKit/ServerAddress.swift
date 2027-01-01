import Foundation

/// Why a typed server address was refused.
public enum AddressError: Error, Equatable, Sendable {
    case empty
    case invalid
    case notHTTPS
}

/// An Audiobookshelf server's address, as the person typed it, made safe to use.
///
/// Always https: no scheme means https, and http is refused, on the home network too, so a
/// password or a token never crosses any network in the clear. A path is kept, because
/// Audiobookshelf can run under a base path.
public struct ServerAddress: Codable, Hashable, Sendable {
    public let url: URL

    public var host: String { url.host() ?? "" }

    /// As it stands in the address field, behind its https://.
    public var typed: String {
        let text = url.absoluteString.dropFirst("https://".count)
        return String(text.hasSuffix("/") ? text.dropLast() : text)
    }

    public init(parsing text: String) throws(AddressError) {
        var typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { throw .empty }
        if !typed.contains("://") { typed = "https://" + typed }
        guard var parts = URLComponents(string: typed),
              let scheme = parts.scheme?.lowercased(),
              let host = parts.host, !host.isEmpty
        else { throw .invalid }
        guard scheme == "https" else { throw .notHTTPS }
        parts.scheme = scheme
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        if !parts.path.hasSuffix("/") { parts.path += "/" }
        guard let url = parts.url else { throw .invalid }
        self.url = url
    }

    enum CodingKeys: String, CodingKey { case url }

    /// A saved address is checked again, so nothing stored can bring back plain http.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let url = try container.decode(URL.self, forKey: .url)
        guard url.scheme == "https", url.host() != nil else {
            throw DecodingError.dataCorruptedError(forKey: .url, in: container, debugDescription: "Not an https address")
        }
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
}

/// `audiolibrary://signin?server=books.example.com` opens the sign-in page with the address filled in. Any web page
/// or message can hold such a link, so it carries an address and nothing else.
public enum SignInLink {
    /// The server's address for the field, or nil for anything but a plain https address.
    public static func address(in url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "audiolibrary", parts.host?.lowercased() == "signin",
              parts.path.isEmpty || parts.path == "/",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let items = parts.queryItems, items.count == 1, items[0].name == "server", let text = items[0].value,
              // No user info, escapes, second query, or letters that only look like others.
              text.count <= 200, text.wholeMatch(of: /(?i:https:\/\/)?[A-Za-z0-9.\-]+(:[0-9]{1,5})?(\/[A-Za-z0-9._~\-\/]*)?/) != nil,
              !text.contains(".."),
              let server = try? ServerAddress(parsing: text), server.url.port.map({ (1...65535).contains($0) }) ?? true
        else { return nil }
        return server.typed
    }
}

extension AddressError {
    /// Plain words for the sign-in screen.
    public var message: String {
        switch self {
        case .empty: "Enter your server's address."
        case .invalid: "That isn't a web address."
        case .notHTTPS: "AudioLibrary needs an https address."
        }
    }
}
