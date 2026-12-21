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

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ABSError.server(0) }
        return HTTPResponse(status: http.statusCode, body: data)
    }
}

extension HTTPTransport {
    /// Sends, turning a dropped or refused connection into `.offline`.
    func exchange(_ request: URLRequest) async throws -> HTTPResponse {
        do {
            return try await send(request)
        } catch let error as ABSError {
            throw error
        } catch is URLError {
            throw ABSError.offline
        }
    }
}
