import Foundation
@testable import UnfoldKit

enum Fixture {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    static func names() -> [String] {
        let urls = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Fixtures") ?? []
        return urls.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }
}

/// A stand-in for the network: answers each request with `handler`, and keeps what it was sent.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: @Sendable (URLRequest) throws -> HTTPResponse
    private var log: [URLRequest] = []

    init(_ handler: @escaping @Sendable (URLRequest) throws -> HTTPResponse) {
        self.handler = handler
    }

    var requests: [URLRequest] { lock.withLock { log } }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let handle = lock.withLock { () -> @Sendable (URLRequest) throws -> HTTPResponse in
            log.append(request)
            return handler
        }
        return try handle(request)
    }

    /// Answers by path ("/status", "/api/libraries"), 404 for anything else.
    static func routes(_ table: [String: (Int, String)]) -> FakeTransport {
        FakeTransport { request in
            let path = request.url?.path() ?? ""
            guard let (status, fixture) = table[path] else { return HTTPResponse(status: 404, body: Data()) }
            return HTTPResponse(status: status, body: fixture.isEmpty ? Data() : try Fixture.data(fixture))
        }
    }
}

extension URLRequest {
    var path: String { url?.path() ?? "" }
    var bodyJSON: [String: Any] {
        guard let httpBody, let object = try? JSONSerialization.jsonObject(with: httpBody) as? [String: Any] else { return [:] }
        return object
    }
}

enum Sample {
    static let server = try! ServerAddress(parsing: "books.example.com")

    static func credentials(access: String = "access-1", refresh: String = "refresh-1") -> Credentials {
        Credentials(server: server, userID: "u1", username: "demo", isAdmin: false,
                    accessToken: access, refreshToken: refresh)
    }

    static let refreshBody = Data(#"{"user":{"id":"u1","username":"demo","type":"user","accessToken":"access-2","refreshToken":"refresh-2"}}"#.utf8)
}
