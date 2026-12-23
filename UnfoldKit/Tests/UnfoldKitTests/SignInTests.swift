import Foundation
import Testing
@testable import UnfoldKit

struct StatusTests {
    @Test func acceptsTheRecordedStatus() async throws {
        let transport = FakeTransport.routes(["/status": (200, "status")])
        let status = try await ABSClient.status(of: Sample.server, transport: transport)
        #expect(status.serverVersion == "2.39.0")
    }

    @Test func refusesAServerThatIsNotAudiobookshelf() {
        let status = ServerStatus(app: "jellyfin", serverVersion: "2.39.0", isInit: true, authMethods: ["local"])
        #expect(throws: ABSError.notAudiobookshelf) { try status.check() }
        let missing = ServerStatus(app: nil, serverVersion: "2.39.0", isInit: true, authMethods: ["local"])
        #expect(throws: ABSError.notAudiobookshelf) { try missing.check() }
    }

    @Test func aPageThatIsNotJSONIsNotAudiobookshelf() async {
        let transport = FakeTransport { _ in HTTPResponse(status: 200, body: Data("<html>".utf8)) }
        await #expect(throws: ABSError.notAudiobookshelf) { try await ABSClient.status(of: Sample.server, transport: transport) }
    }

    @Test func refusesVersionsBefore2_26() {
        let old = ServerStatus(app: "audiobookshelf", serverVersion: "2.19.4", isInit: true, authMethods: ["local"])
        #expect(throws: ABSError.serverTooOld("2.19.4")) { try old.check() }
        let unknown = ServerStatus(app: "audiobookshelf", serverVersion: nil, isInit: true, authMethods: ["local"])
        #expect(throws: (any Error).self) { try unknown.check() }
        #expect(ServerStatus.version("2.26.0", isAtLeast: "2.26.0"))
        #expect(ServerStatus.version("3.0.0-beta.1", isAtLeast: "2.26.0"))
        #expect(!ServerStatus.version("2.9.0", isAtLeast: "2.26.0"))
    }

    @Test func refusesAServerWithoutPasswordSignIn() {
        let status = ServerStatus(app: "audiobookshelf", serverVersion: "2.39.0", isInit: true, authMethods: ["openid"])
        #expect(throws: ABSError.noPasswordSignIn) { try status.check() }
    }
}

struct SignInTests {
    @Test func postsLoginWithReturnTokensHeader() async throws {
        let transport = FakeTransport.routes(["/login": (200, "login")])
        _ = try await ABSClient.signIn(to: Sample.server, username: "demo", password: "pw", transport: transport)
        let sent = try #require(transport.requests.first)
        #expect(sent.httpMethod == "POST")
        #expect(sent.path == "/login")
        #expect(sent.value(forHTTPHeaderField: "x-return-tokens") == "true")
        #expect(sent.bodyJSON["username"] as? String == "demo")
        #expect(sent.bodyJSON["password"] as? String == "pw")
    }

    @Test func readsTokensFromUser() async throws {
        let transport = FakeTransport.routes(["/login": (200, "login")])
        let credentials = try await ABSClient.signIn(to: Sample.server, username: "demo", password: "pw", transport: transport)
        #expect(credentials.accessToken == "test-access-token")
        #expect(credentials.refreshToken == "test-refresh-token")
        #expect(credentials.username == "demo")
        #expect(!credentials.isAdmin)
        #expect(!credentials.userID.isEmpty)
        #expect(credentials.server == Sample.server)
    }

    @Test func wrongPasswordOn401() async {
        let transport = FakeTransport { _ in HTTPResponse(status: 401, body: Data("Unauthorized".utf8)) }
        await #expect(throws: ABSError.wrongPassword) {
            try await ABSClient.signIn(to: Sample.server, username: "demo", password: "no", transport: transport)
        }
    }

    @Test func tooManyTriesOn429() async {
        let transport = FakeTransport { _ in HTTPResponse(status: 429, body: Data()) }
        await #expect(throws: ABSError.tooManyTries) {
            try await ABSClient.signIn(to: Sample.server, username: "demo", password: "no", transport: transport)
        }
    }

    @Test func noConnectionIsOffline() async {
        let transport = FakeTransport { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: ABSError.offline) {
            try await ABSClient.signIn(to: Sample.server, username: "demo", password: "pw", transport: transport)
        }
    }
}
