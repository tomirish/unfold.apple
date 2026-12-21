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

    @Test func refusedRefreshSignsOut() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let keeper = TokenKeeper(store: store, transport: transport(refreshStatus: 401))
        await #expect(throws: ABSError.signedOut) { try await keeper.refresh(after: "access-1") }
        #expect(try store.load() == nil)
        #expect(await keeper.current == nil)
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
        await keeper.signOut()
        let sent = try #require(net.requests.first)
        #expect(sent.path == "/logout" && sent.httpMethod == "POST")
        #expect(sent.value(forHTTPHeaderField: "x-refresh-token") == "refresh-1")
        #expect(try store.load() == nil)
    }

    @Test func signOutForgetsEvenOffline() async throws {
        let store = InMemorySecretStore(Sample.credentials())
        let keeper = TokenKeeper(store: store, transport: FakeTransport { _ in throw URLError(.notConnectedToInternet) })
        await keeper.signOut()
        #expect(try store.load() == nil)
    }
}
