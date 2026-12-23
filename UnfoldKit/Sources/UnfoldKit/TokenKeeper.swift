import Foundation

/// Holds the signed-in credentials and refreshes the access token, one refresh at a time.
///
/// Audiobookshelf rotates the refresh token on every refresh (keeping the old one for a short
/// grace), so the new pair is saved before anyone retries. Only signing out, or signing in again,
/// replaces the credentials: the server answers 401 for its own troubles too, so a refused refresh
/// is tried once more, then reported on `refusals` for the app to ask the person to sign in.
public actor TokenKeeper {
    private struct Refresh {
        let held: Credentials
        let task: Task<Credentials, any Error>
    }

    private let store: any SecretStore
    private let transport: any HTTPTransport
    private let retryAfter: Duration
    private let refused: AsyncStream<Void>.Continuation
    private var credentials: Credentials?
    private var refreshing: Refresh?
    /// The refresh was refused twice: ask no more until `tryAgain()` or a new sign-in.
    private var isRefused = false
    /// Signing out: the store is already empty and stays so.
    private var isLeaving = false
    /// The store refused the newest credentials, so they are only in memory.
    private var needsSaving = false
    /// The store was locked, so whether someone is signed in is not known yet.
    private var isLocked = false

    /// One element each time the server has refused the sign-in.
    public nonisolated let refusals: AsyncStream<Void>

    public init(store: any SecretStore, transport: any HTTPTransport, retryAfter: Duration = .seconds(3)) {
        self.store = store
        self.transport = transport
        self.retryAfter = retryAfter
        do {
            self.credentials = try store.load()
        } catch {
            self.isLocked = error is SecretsLocked
        }
        (refusals, refused) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    deinit { refused.finish() }

    public var current: Credentials? { credentials }

    /// Who is signed in, read again if the store was locked before. Throws while it still is.
    public func saved() throws(SecretsLocked) -> Credentials? {
        guard isLocked else { return credentials }
        do {
            credentials = try store.load()
        } catch {
            if error is SecretsLocked { throw SecretsLocked() }
        }
        isLocked = false
        return credentials
    }

    public func adopt(_ new: Credentials) throws {
        try store.save(new)
        isLocked = false
        credentials = new
        isRefused = false
        isLeaving = false
        needsSaving = false
    }

    /// The access token, for `account` when one is given: someone else's is never handed out.
    public func accessToken(for account: Account? = nil) throws(ABSError) -> String {
        let held = try held(for: account)
        if needsSaving { save(held) }
        return held.accessToken
    }

    /// A fresh access token after `rejected` was refused. Calls that arrive together share one refresh.
    public func refresh(after rejected: String, for account: Account? = nil) async throws -> String {
        let held = try held(for: account)
        if held.accessToken != rejected { return held.accessToken }
        guard !isRefused else { throw ABSError.signedOut }
        let refresh: Refresh
        if let refreshing, refreshing.held == held {
            refresh = refreshing
        } else {
            refresh = Refresh(held: held, task: Task { try await self.renew(held) })
            refreshing = refresh
        }
        _ = try await refresh.task.value
        guard let now = credentials, now.account == held.account else { throw CancellationError() }
        return now.accessToken
    }

    /// Asks once more after a refusal, when Unfold comes to the front. True when it worked.
    public func tryAgain() async -> Bool {
        guard let held = credentials else { return false }
        isRefused = false
        return (try? await refresh(after: held.accessToken)) != nil
    }

    /// The first step of signing out: nothing is left on the device from here on. The tokens stay
    /// in memory for the last sync, until `signOut()`.
    public func leave() {
        isLeaving = true
        try? store.delete()
    }

    /// Forgets everything here at once, and returns the sign-out on the server (best effort). It
    /// waits for a refresh already on its way, because only the newest refresh token ends the session.
    @discardableResult
    public func signOut() -> Task<Void, Never> {
        leave()
        let held = credentials
        let pending = refreshing?.held == held ? refreshing?.task : nil
        let transport = self.transport
        credentials = nil
        refreshing = nil
        return Task {
            guard let held else { return }
            let newest = (try? await pending?.value) ?? held
            var request = URLRequest(url: newest.server.endpoint("logout"))
            request.httpMethod = "POST"
            request.setValue(newest.refreshToken, forHTTPHeaderField: "x-refresh-token")
            _ = try? await transport.exchange(request)
        }
    }

    private func held(for account: Account?) throws(ABSError) -> Credentials {
        guard let credentials, account == nil || credentials.account == account else { throw .signedOut }
        return credentials
    }

    /// Asks for new tokens, and holds them only if `held` is still what is held here: the person may
    /// have signed out, or someone else signed in, while the server was answering.
    private func renew(_ held: Credentials) async throws -> Credentials {
        defer { if refreshing?.held == held { refreshing = nil } }
        let new: Credentials
        do {
            new = try await Self.requestRefresh(for: held, over: transport)
        } catch ABSError.signedOut {
            try await Task.sleep(for: retryAfter)
            do {
                new = try await Self.requestRefresh(for: held, over: transport)
            } catch ABSError.signedOut {
                if credentials == held {
                    isRefused = true
                    refused.yield()
                }
                throw ABSError.signedOut
            }
        }
        if credentials == held {
            credentials = new
            save(new)
        }
        return new
    }

    /// A store that refuses costs nothing now: the tokens work from memory, and the next call saves again.
    private func save(_ new: Credentials) {
        guard !isLeaving else { return }
        do {
            try store.save(new)
            needsSaving = false
        } catch {
            needsSaving = true
        }
    }

    private static func requestRefresh(for held: Credentials, over transport: any HTTPTransport) async throws -> Credentials {
        var request = URLRequest(url: held.server.endpoint("auth/refresh"))
        request.httpMethod = "POST"
        request.setValue(held.refreshToken, forHTTPHeaderField: "x-refresh-token")
        let response = try await transport.exchange(request)
        switch response.status {
        case 200..<300:
            guard let user = try? JSONDecoder().decode(LoginResponse.self, from: response.body).user,
                  let access = user.accessToken else { throw ABSError.server(response.status) }
            var new = held
            new.accessToken = access
            new.refreshToken = user.refreshToken ?? held.refreshToken
            return new
        case 401:
            throw ABSError.signedOut
        default:
            throw ABSError.server(response.status)
        }
    }
}
