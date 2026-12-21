import Foundation

/// Holds the signed-in credentials and refreshes the access token, one refresh at a time.
///
/// Audiobookshelf rotates the refresh token on every refresh (keeping the old one for a short
/// grace), so the new pair is saved before anyone retries. A refused refresh signs out; a dropped
/// connection never does.
public actor TokenKeeper {
    private let store: any SecretStore
    private let transport: any HTTPTransport
    private var credentials: Credentials?
    private var refreshing: Task<Credentials, any Error>?

    public init(store: any SecretStore, transport: any HTTPTransport) {
        let loaded = try? store.load()
        self.store = store
        self.transport = transport
        self.credentials = loaded
    }

    public var current: Credentials? { credentials }

    public func adopt(_ new: Credentials) throws {
        try store.save(new)
        credentials = new
    }

    public func accessToken() throws(ABSError) -> String {
        guard let credentials else { throw .signedOut }
        return credentials.accessToken
    }

    /// A fresh access token after `rejected` was refused. Calls that arrive together share one refresh.
    public func refresh(after rejected: String) async throws -> String {
        guard let held = credentials else { throw ABSError.signedOut }
        if held.accessToken != rejected { return held.accessToken }
        if let refreshing { return try await refreshing.value.accessToken }
        let transport = self.transport
        let task = Task { try await Self.requestRefresh(for: held, over: transport) }
        refreshing = task
        defer { refreshing = nil }
        do {
            let new = try await task.value
            try store.save(new)
            credentials = new
            return new.accessToken
        } catch ABSError.signedOut {
            forgetLocally()
            throw ABSError.signedOut
        }
    }

    /// Signs out on the server (best effort), then forgets everything here.
    public func signOut() async {
        if let held = credentials {
            var request = URLRequest(url: held.server.endpoint("logout"))
            request.httpMethod = "POST"
            request.setValue(held.refreshToken, forHTTPHeaderField: "x-refresh-token")
            _ = try? await transport.exchange(request)
        }
        forgetLocally()
    }

    public func forget() {
        forgetLocally()
    }

    private func forgetLocally() {
        try? store.delete()
        credentials = nil
    }

    private static func requestRefresh(for held: Credentials, over transport: any HTTPTransport) async throws -> Credentials {
        var request = URLRequest(url: held.server.endpoint("auth/refresh"))
        request.httpMethod = "POST"
        request.setValue(held.refreshToken, forHTTPHeaderField: "x-refresh-token")
        let response = try await transport.exchange(request)
        switch response.status {
        case 200..<300:
            let user = try JSONDecoder().decode(LoginResponse.self, from: response.body).user
            guard let access = user.accessToken else { throw ABSError.signedOut }
            var new = held
            new.accessToken = access
            new.refreshToken = user.refreshToken ?? held.refreshToken
            return new
        case 401, 403:
            throw ABSError.signedOut
        default:
            throw ABSError.server(response.status)
        }
    }
}
