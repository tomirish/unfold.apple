import Foundation
import Testing
@testable import UnfoldKit

struct TransportErrorTests {
    private func thrown(_ code: URLError.Code) async -> (any Error)? {
        let net = FakeTransport { _ in throw URLError(code) }
        do {
            _ = try await net.exchange(URLRequest(url: Sample.server.endpoint("status")))
            return nil
        } catch {
            return error
        }
    }

    @Test(arguments: [URLError.Code.notConnectedToInternet, .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
                      .secureConnectionFailed])
    func aLostConnectionIsOffline(code: URLError.Code) async {
        #expect(await thrown(code) as? ABSError == .offline)
    }

    @Test(arguments: [URLError.Code.serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                      .serverCertificateHasUnknownRoot])
    func aBadCertificateIsNotOffline(code: URLError.Code) async {
        #expect(await thrown(code) as? ABSError == .untrustedCertificate)
    }

    @Test func aCancelledCallIsNotAnError() async {
        #expect(await thrown(.cancelled) is CancellationError)
    }

    @Test func saysWhatIsWrongInPlainWords() {
        #expect(ABSError.untrustedCertificate.message == "This server's certificate isn't trusted by this device.")
        #expect(ABSError.redirected("www.example.com").message == "This server sends you to www.example.com. Use that address.")
        #expect(ABSError.server(404).message == "Your server doesn't have this.")
        #expect(ABSError.server(403).message == "This account isn't allowed to do that.")
        for code in [0, 200, 404, 403, 500, 502] { #expect(ABSError.server(code).message.allSatisfy { !$0.isNumber }) }
    }
}

/// Answers inside URLSession itself, so redirects take the real path. `books.example.com/login`
/// and `/status` send you to another host, `/moved` to a path on the same one.
private final class RedirectingServer: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [String: [URLRequest]] = [:]

    /// What reached the server for one test, told apart by a header.
    static func requests(_ test: String) -> [URLRequest] { lock.withLock { log[test] ?? [] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let test = request.value(forHTTPHeaderField: "x-test") ?? "lost"
        Self.lock.withLock { Self.log[test, default: []].append(request) }
        let url = request.url!
        let target: String? = switch (url.host(), url.path()) {
        case ("books.example.com", "/login"), ("books.example.com", "/status"): "https://www.example.com\(url.path())"
        case ("books.example.com", "/abs/status"): "https://www.example.com:8443/library/status"
        case ("books.example.com", "/plain"): "http://books.example.com/plain"
        case ("books.example.com", "/moved"): "https://books.example.com/here"
        default: nil
        }
        if let target {
            let response = HTTPURLResponse(url: url, statusCode: 308, httpVersion: nil, headerFields: ["Location": target])!
            var next = request
            next.url = URL(string: target)
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        } else {
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
            client?.urlProtocol(self, didLoad: Data("ok".utf8))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct URLSessionTransportTests {
    private let test = UUID().uuidString

    private func exchange(_ method: String, _ address: String) async throws -> HTTPResponse {
        let configuration = URLSessionTransport.configuration()
        configuration.protocolClasses = [RedirectingServer.self]
        var request = URLRequest(url: URL(string: address)!)
        request.httpMethod = method
        request.setValue(test, forHTTPHeaderField: "x-test")
        request.setValue("Bearer access-1", forHTTPHeaderField: "Authorization")
        if method == "POST" { request.httpBody = Data(#"{"password":"pw"}"#.utf8) }
        return try await URLSessionTransport(configuration: configuration).exchange(request)
    }

    private func download(_ address: String, to place: URL) async throws -> Int {
        let configuration = URLSessionTransport.configuration()
        configuration.protocolClasses = [RedirectingServer.self]
        var request = URLRequest(url: URL(string: address)!)
        request.setValue(test, forHTTPHeaderField: "x-test")
        request.setValue("Bearer access-1", forHTTPHeaderField: "Authorization")
        return try await URLSessionTransport(configuration: configuration).named { try await $0.download(request, to: place) { _ in } }
    }

    private var hosts: [String?] { RedirectingServer.requests(test).map { $0.url?.host() } }

    @Test func aPasswordIsNeverSentOnToAnotherAddress() async {
        await #expect(throws: ABSError.redirected("www.example.com")) { try await exchange("POST", "https://books.example.com/login") }
        #expect(hosts == ["books.example.com"])
    }

    @Test func aGetIsNotFollowedToAnotherHostEither() async {
        await #expect(throws: ABSError.redirected("www.example.com")) { try await exchange("GET", "https://books.example.com/status") }
        #expect(hosts == ["books.example.com"])
    }

    @Test func theAddressNamedIsTheOneToTypeIn() async {
        await #expect(throws: ABSError.redirected("www.example.com:8443/library")) {
            try await exchange("GET", "https://books.example.com/abs/status")
        }
    }

    @Test func httpsNeverBecomesHttp() async {
        await #expect(throws: ABSError.redirected("http://books.example.com")) { try await exchange("GET", "https://books.example.com/plain") }
        #expect(hosts == ["books.example.com"])
    }

    @Test func aGetIsFollowedOnTheSameServer() async throws {
        #expect(try await exchange("GET", "https://books.example.com/moved").status == 200)
        #expect(RedirectingServer.requests(test).map(\.path) == ["/moved", "/here"])
        #expect(RedirectingServer.requests(test).last?.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
    }

    @Test func aPostIsNotFollowedAnywhere() async {
        await #expect(throws: ABSError.redirected("books.example.com")) { try await exchange("POST", "https://books.example.com/moved") }
        #expect(RedirectingServer.requests(test).count == 1)
    }

    /// A file follows the same rules, and lies where it was asked to.
    @Test func aFileComesOnlyFromTheSameServer() async throws {
        let place = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        await #expect(throws: ABSError.redirected("www.example.com")) { try await download("https://books.example.com/status", to: place) }
        #expect(hosts == ["books.example.com"] && !FileManager.default.fileExists(atPath: place.path(percentEncoded: false)))
        #expect(try await download("https://books.example.com/moved", to: place) == 200)
        #expect(RedirectingServer.requests(test).last?.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
        #expect(try Data(contentsOf: place) == Data("ok".utf8))
        try FileManager.default.removeItem(at: place)
    }

    /// Audiobookshelf 2.x answers with account tokens and no Cache-Control, so nothing may be kept.
    @Test func keepsNoAnswersAndNoCookies() {
        let configuration = URLSessionTransport.configuration()
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpCookieStorage == nil)
        #expect(!configuration.httpShouldSetCookies)
        #expect(configuration.urlCredentialStorage == nil)
        #expect(configuration.timeoutIntervalForRequest == 15)
    }
}
