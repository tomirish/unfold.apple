import Foundation
import Synchronization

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
    /// The same with the body of a 200 put into a file, and never held in memory. Answers the status; `progress` is 0 to 1.
    func download(_ request: URLRequest, to place: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Int
}

extension HTTPTransport {
    /// For the stand-ins of the tests, whose files are small.
    public func download(_ request: URLRequest, to place: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Int {
        let response = try await send(request)
        if response.status == 200 { try response.body.write(to: place) }
        return response.status
    }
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
        return HTTPResponse(status: try Self.status(of: response), body: data)
    }

    public func download(_ request: URLRequest, to place: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Int {
        let (arrived, response) = try await session.download(for: request, delegate: RedirectRule(progress: progress))
        defer { try? FileManager.default.removeItem(at: arrived) }
        let status = try Self.status(of: response)
        if status == 200 { try FileManager.default.moveItem(at: arrived, to: place) }
        return status
    }

    private static func status(of response: URLResponse) throws -> Int {
        guard let http = response as? HTTPURLResponse else { throw ABSError.server(0) }
        if (300..<400).contains(http.statusCode), let from = http.url,
           let target = http.value(forHTTPHeaderField: "Location").flatMap({ URL(string: $0, relativeTo: from)?.absoluteURL }) {
            throw ABSError.redirected(RedirectRule.address(of: target, askedFor: from))
        }
        return http.statusCode
    }
}

/// Follows a redirect only for a GET that stays on the same scheme, host and port, so a password or
/// a token never goes anywhere but the address the person typed. Audiobookshelf's own API never
/// redirects; what does is a proxy in front of it.
private final class RedirectRule: NSObject, URLSessionTaskDelegate {
    private let progress: (@Sendable (Double) -> Void)?
    /// Kept as long as the task has its delegate.
    private let following = Mutex<NSKeyValueObservation?>(nil)

    init(progress: (@Sendable (Double) -> Void)? = nil) { self.progress = progress }

    /// A download that is waited for tells its delegate no bytes, so its own count is followed.
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        guard let progress else { return }
        let seen = task.progress.observe(\.fractionCompleted) { now, _ in progress(now.fractionCompleted) }
        following.withLock { $0 = seen }
    }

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
    func exchange(_ request: URLRequest) async throws -> HTTPResponse { try await named { try await $0.send(request) } }

    /// The same for any call.
    func named<Answer>(_ call: (Self) async throws -> Answer) async throws -> Answer {
        do {
            return try await call(self)
        } catch let error as ABSError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .cancelled:
                throw CancellationError()
            case .cannotWriteToFile, .cannotCreateFile:
                throw error
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .serverCertificateHasUnknownRoot:
                throw ABSError.untrustedCertificate
            default:
                throw ABSError.offline
            }
        }
    }
}
