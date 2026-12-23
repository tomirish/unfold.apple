import Foundation

/// What came back from the server: the status code and the body.
public struct HTTPResponse: Sendable {
    public let status: Int
    public let body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// The one door to the network, so tests can stand in for it.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

/// The real transport, over URLSession.
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = Self.configuration()) {
        session = URLSession(configuration: configuration)
    }

    /// Nothing kept: Audiobookshelf answers with account tokens and never says not to cache them,
    /// and a stray cookie could make signing out end the wrong session.
    public static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 15
        return configuration
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (data, response) = try await session.data(for: request, delegate: RedirectRule())
        guard let http = response as? HTTPURLResponse else { throw ABSError.server(0) }
        if (300..<400).contains(http.statusCode), let from = http.url,
           let target = http.value(forHTTPHeaderField: "Location").flatMap({ URL(string: $0, relativeTo: from)?.absoluteURL }) {
            throw ABSError.redirected(RedirectRule.address(of: target, askedFor: from))
        }
        return HTTPResponse(status: http.statusCode, body: data)
    }
}

/// Follows a redirect only for a GET that stays on the same scheme, host and port, so a password or
/// a token never goes anywhere but the address the person typed. Audiobookshelf's own API never
/// redirects; what does is a proxy in front of it.
private final class RedirectRule: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let original = task.originalRequest, original.httpMethod == "GET", request.httpMethod == "GET",
              let from = original.url, let to = request.url, Self.origin(from) == Self.origin(to) else {
            completionHandler(nil)
            return
        }
        // URLSession drops this header on a redirect.
        var next = request
        next.setValue(original.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        completionHandler(next)
    }

    private static func origin(_ url: URL) -> [String] {
        let scheme = url.scheme?.lowercased() ?? ""
        return [scheme, url.host()?.lowercased() ?? "", String(url.port ?? (scheme == "https" ? 443 : 80))]
    }

    /// The address to type in to reach `target`: without the part of the path that was only the
    /// question asked, so "https://www.example.com/abs/login" reads "www.example.com/abs".
    static func address(of target: URL, askedFor asked: URL) -> String {
        var kept = target.pathComponents.filter { $0 != "/" }
        var question = asked.pathComponents.filter { $0 != "/" }
        var shared = false
        while let last = kept.last, last == question.last {
            kept.removeLast()
            question.removeLast()
            shared = true
        }
        let scheme = target.scheme?.lowercased() ?? "https"
        let port = target.port.map { ":\($0)" } ?? ""
        let path = shared && !kept.isEmpty ? "/" + kept.joined(separator: "/") : ""
        return (scheme == "https" ? "" : scheme + "://") + (target.host() ?? "") + port + path
    }
}

extension HTTPTransport {
    /// Sends, turning a dropped or refused connection into `.offline`, a certificate this device
    /// doesn't trust into `.untrustedCertificate`, and a cancelled call into `CancellationError`.
    func exchange(_ request: URLRequest) async throws -> HTTPResponse {
        do {
            return try await send(request)
        } catch let error as ABSError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .cancelled:
                throw CancellationError()
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .serverCertificateHasUnknownRoot:
                throw ABSError.untrustedCertificate
            default:
                throw ABSError.offline
            }
        }
    }
}
