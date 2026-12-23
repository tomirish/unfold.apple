import Foundation
import Testing
@testable import UnfoldKit

struct TokenKeeperTests {
    /// /api/libraries refuses the old token and accepts the new one; /auth/refresh hands out access-2.
    private func transport(refreshStatus: Int = 200) -> FakeTransport {
        FakeTransport { request in
            switch request.path {
            case "/auth/refresh":
                return HTTPResponse(status: refreshStatus, body: refreshStatus == 200 ? Sample.refreshBody : Data())
            case "/api/libraries":
                let ok = request.value(forHTTPHeaderField: "Authorization") == "Bearer access-2"
                return HTTPResponse(status: ok ? 200 : 401, body: ok ? try Fixture.data("libraries") : Data())
            default:
                return HTTPResponse(status: 404, body: Data())
            }
        }
    }

    @Test func refreshesOnceOn401ThenRetries() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let net = transport()
        let keeper = TokenKeeper(store: store, transport: net)
        let client = ABSClient(server: Sample.server, keeper: keeper, transport: net)
        let libraries = try await client.libraries()
        #expect(libraries.map(\.name) == ["Audiobooks"])
        let refreshes = net.requests.filter { $0.path == "/auth/refresh" }
        #expect(refreshes.count == 1)
        #expect(refreshes.first?.value(forHTTPHeaderField: "x-refresh-token") == "refresh-1")
        #expect(net.requests.filter { $0.path == "/api/libraries" }.count == 2)
    }

    @Test func savesTheRotatedRefreshTokenBeforeRetrying() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let keeper = TokenKeeper(store: store, transport: transport())
        let token = try await keeper.refresh(after: "access-1")
        #expect(token == "access-2")
        let saved = try #require(try store.load())
        #expect(saved.accessToken == "access-2")
        #expect(saved.refreshToken == "refresh-2")
    }

    @Test func twoRejectionsAtOnceShareOneRefresh() async throws {
        let net = transport()
        let keeper = TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net)
        async let a = keeper.refresh(after: "access-1")
        async let b = keeper.refresh(after: "access-1")
        let (x, y) = try await (a, b)
        #expect(x == "access-2" && y == "access-2")
        #expect(net.requests.filter { $0.path == "/auth/refresh" }.count == 1)
    }

    @Test func oneRefusedRefreshIsTriedAgain() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let tries = Counter()
        let net = FakeTransport { _ in
            tries.next() == 1 ? HTTPResponse(status: 401, body: Data()) : HTTPResponse(status: 200, body: Sample.refreshBody)
        }
        let keeper = TokenKeeper(store: store, transport: net, retryAfter: .milliseconds(1))
        #expect(try await keeper.refresh(after: "access-1") == "access-2")
        #expect(try store.load()?.refreshToken == "refresh-2")
    }

    @Test func aRefusedRefreshKeepsTheCredentialsAndSaysSo() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let net = transport(refreshStatus: 401)
        let keeper = TokenKeeper(store: store, transport: net, retryAfter: .milliseconds(1))
        await #expect(throws: ABSError.signedOut) { try await keeper.refresh(after: "access-1") }
        #expect(try store.load() == Sample.credentials())
        #expect(await keeper.current == Sample.credentials())
        var refusals = keeper.refusals.makeAsyncIterator()
        #expect(await refusals.next() != nil)
        // No more asking until the app says so.
        await #expect(throws: ABSError.signedOut) { try await keeper.refresh(after: "access-1") }
        #expect(net.requests.count == 2)
        #expect(await keeper.tryAgain() == false)
        #expect(net.requests.count == 4)
    }

    @Test func a403FromAProxyIsAServerProblem() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let keeper = TokenKeeper(store: store, transport: transport(refreshStatus: 403), retryAfter: .milliseconds(1))
        await #expect(throws: ABSError.server(403)) { try await keeper.refresh(after: "access-1") }
        #expect(try store.load() == Sample.credentials())
    }

    @Test func aWebPageInsteadOfTokensIsAServerProblem() async throws {
        let keeper = TokenKeeper(store: InMemorySecretStore(Sample.credentials()),
                                 transport: FakeTransport { _ in HTTPResponse(status: 200, body: Data("<html>".utf8)) })
        await #expect(throws: ABSError.server(200)) { try await keeper.refresh(after: "access-1") }
    }

    @Test func noConnectionNeverSignsOut() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let keeper = TokenKeeper(store: store, transport: FakeTransport { _ in throw URLError(.timedOut) })
        await #expect(throws: ABSError.offline) { try await keeper.refresh(after: "access-1") }
        #expect(try store.load() == Sample.credentials())
    }

    @Test func neverSendsTheRefreshTokenAsBearer() async throws {
        let net = transport()
        let keeper = TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net)
        _ = try await ABSClient(server: Sample.server, keeper: keeper, transport: net).libraries()
        for request in net.requests {
            #expect(request.value(forHTTPHeaderField: "Authorization")?.contains("refresh") != true)
        }
    }

    @Test func signOutPostsLogoutWithRefreshTokenThenForgets() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }
        let keeper = TokenKeeper(store: store, transport: net)
        await keeper.signOut().value
        let sent = try #require(net.requests.first)
        #expect(sent.path == "/logout" && sent.httpMethod == "POST")
        #expect(sent.value(forHTTPHeaderField: "x-refresh-token") == "refresh-1")
        #expect(try store.load() == nil)
    }

    @Test func signOutForgetsEvenOffline() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let keeper = TokenKeeper(store: store, transport: FakeTransport { _ in throw URLError(.notConnectedToInternet) })
        await keeper.signOut().value
        #expect(try store.load() == nil)
    }

    // MARK: Signing out, or signing in as someone else, while a refresh is on its way

    private static let second = Credentials(server: Sample.server, userID: "u2", username: "second", isAdmin: false,
                                            accessToken: "access-b", refreshToken: "refresh-b")

    @Test func aRefreshThatFinishesAfterSignOutLeavesNothing() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let net = GatedTransport()
        let keeper = TokenKeeper(store: store, transport: net)
        let refresh = Task { try await keeper.refresh(after: "access-1") }
        await net.arrived("/auth/refresh")
        let logout = await keeper.signOut()
        #expect(try store.load() == nil)
        net.open()
        _ = try? await refresh.value
        await logout.value
        #expect(try store.load() == nil)
        #expect(await keeper.current == nil)
        // The server has replaced refresh-1, so only the new one ends the session there.
        let sent = net.requests.filter { $0.path == "/logout" }
        #expect(sent.map { $0.value(forHTTPHeaderField: "x-refresh-token") } == ["refresh-2"])
    }

    @Test func aRefreshThatFinishesAfterSomeoneElseSignsInLeavesTheirs() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let net = GatedTransport()
        let keeper = TokenKeeper(store: store, transport: net)
        let refresh = Task { try await keeper.refresh(after: "access-1") }
        await net.arrived("/auth/refresh")
        try await keeper.adopt(Self.second)
        net.open()
        await #expect(throws: (any Error).self) { try await refresh.value }
        #expect(try store.load() == Self.second)
        #expect(await keeper.current == Self.second)
    }

    @Test func aClientNeverSendsSomeoneElsesToken() async throws {
        let net = transport()
        let keeper = TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net)
        let mine = ABSClient(server: Sample.server, keeper: keeper, transport: net, userID: "u1")
        try await keeper.adopt(Self.second)
        await #expect(throws: ABSError.signedOut) { try await mine.libraries() }
        await #expect(throws: ABSError.signedOut) { try await keeper.refresh(after: "access-1", for: Sample.credentials().account) }
        #expect(net.requests.isEmpty)
    }

    @Test func leavingEmptiesTheStoreButTheLastSyncStillHasAToken() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let keeper = TokenKeeper(store: store, transport: transport())
        await keeper.leave()
        #expect(try store.load() == nil)
        #expect(try await keeper.accessToken() == "access-1")
        #expect(try await keeper.refresh(after: "access-1") == "access-2")
        #expect(try store.load() == nil)
    }

    /// Started by the system before the first unlock, Unfold took the person for signed out.
    @Test func aLockedStoreIsReadAgainOnceUnlocked() async throws {
        let store = StubbornStore(Sample.credentials())
        store.isLocked = true
        let keeper = TokenKeeper(store: store, transport: transport())
        await #expect(throws: SecretsLocked.self) { try await keeper.saved() }
        store.isLocked = false
        #expect(try await keeper.saved() == Sample.credentials())
        #expect(try await keeper.accessToken() == "access-1")
    }

    @Test func anEmptyStoreMeansSignedOut() async throws {
        #expect(try await TokenKeeper(store: InMemorySecretStore(), transport: transport()).saved() == nil)
    }

    // MARK: A store that refuses to save

    @Test func aFailedSaveStillGivesTheNewTokenAndIsTriedAgain() async throws {
        let store = StubbornStore(Sample.credentials())
        let keeper = TokenKeeper(store: store, transport: transport())
        store.refuses = true
        #expect(try await keeper.refresh(after: "access-1") == "access-2")
        #expect(try await keeper.accessToken() == "access-2")
        #expect(try store.load()?.refreshToken == "refresh-1")
        store.refuses = false
        #expect(try await keeper.accessToken() == "access-2")
        #expect(try store.load()?.refreshToken == "refresh-2")
    }
}
