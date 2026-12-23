import Foundation
import Testing
@testable import UnfoldKit

private func client(_ net: FakeTransport) -> ABSClient {
    ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
              transport: net)
}

struct StatsTests {
    @Test func decodesTheRecordedStats() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("listening-stats")) }
        let stats = try await client(net).listeningStats()
        #expect(net.requests.first?.path == "/api/me/listening-stats")
        #expect(stats.totalTime == 61.5)
        #expect(stats.topBooks(5) == [BookTotal(id: "0e2e3f90-fccd-4b3d-8d8c-d001f8da2473", title: "Three Parts",
                                               author: "Ben Example", seconds: 61.5)])
        #expect(stats.recentSessions.first?.displayTitle == "Three Parts")
    }

    private func stats(_ days: [String: Double]) throws -> ListeningStats {
        let body = try JSONSerialization.data(withJSONObject: ["totalTime": 0, "today": 0, "days": days, "items": [:],
                                                               "recentSessions": []])
        return try JSONDecoder().decode(ListeningStats.self, from: body)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private var today: Date { DateComponents(calendar: calendar, year: 2026, month: 12, day: 21).date! }

    @Test func lastSevenDaysEndToday() throws {
        let days = try stats(["2026-12-21": 60, "2026-12-15": 30, "2026-12-14": 999]).lastDays(7, endingOn: today, calendar: calendar)
        #expect(days.map(\.day) == ["2026-12-15", "2026-12-16", "2026-12-17", "2026-12-18", "2026-12-19", "2026-12-20", "2026-12-21"])
        #expect(days.map(\.seconds) == [30, 0, 0, 0, 0, 0, 60])
    }

    /// The server's dates are Gregorian; a phone set to the Buddhist calendar says 2569.
    @Test func daysMatchOnAnyCalendar() throws {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        let stats = try stats(["2026-12-21": 60, "2026-12-20": 30])
        #expect(stats.lastDays(2, endingOn: today, calendar: buddhist).map(\.seconds) == [30, 60])
        #expect(stats.streak(endingOn: today, calendar: buddhist) == 2)
    }

    @Test func aStreakSurvivesUntilTodaysListening() throws {
        #expect(try stats(["2026-12-21": 10, "2026-12-20": 10, "2026-12-18": 10]).streak(endingOn: today, calendar: calendar) == 2)
        #expect(try stats(["2026-12-20": 10, "2026-12-19": 10]).streak(endingOn: today, calendar: calendar) == 2)
        #expect(try stats(["2026-12-19": 10]).streak(endingOn: today, calendar: calendar) == 0)
    }
}

struct UserAPITests {
    @Test func decodesTheRecordedAccounts() async throws {
        let net = FakeTransport.routes(["/api/users": (200, "users"), "/api/users/online": (200, "users-online")])
        let api = client(net)
        let users = try await api.users()
        #expect(users.map(\.username) == ["root", "demo"])
        #expect(users.map(\.type) == [.root, .user])
        #expect(users[1].permissions.download && !users[1].permissions.delete)
        #expect(try await api.listeningUserIDs(now: Date()).isEmpty)
    }

    /// Anyone with the web page open counted as listening, and someone on the phone never did.
    @Test func listeningNowMeansASessionThatMovedLately() async throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let net = FakeTransport { _ in
            HTTPResponse(status: 200, body: Data(#"{"usersOnline":[{"id":"web"}],"openSessions":[{"id":"s1","userId":"playing","updatedAt":999990000},{"id":"s2","userId":"paused","updatedAt":999000000},{"id":"s3","userId":"unknown"},{"id":"s4"}]}"#.utf8))
        }
        #expect(try await client(net).listeningUserIDs(now: now) == ["playing"])
    }

    @Test func createsWithAPasswordAndPermissions() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("user-create")) }
        var permissions = ServerUser.Permissions()
        permissions.download = false
        let made = try await client(net).createUser(NewUser(username: "reader", password: "pw", permissions: permissions))
        #expect(made.username == "reader")
        let request = try #require(net.requests.first)
        #expect(request.httpMethod == "POST" && request.path == "/api/users")
        #expect(request.bodyJSON["password"] as? String == "pw")
        #expect(request.bodyJSON["type"] as? String == "user")
        #expect((request.bodyJSON["permissions"] as? [String: Any])?["download"] as? Bool == false)
    }

    @Test func aChangeSendsOnlyWhatChanged() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: try Fixture.data("user-update")) }
        let updated = try await client(net).updateUser("a1", UserChange(isActive: false))
        #expect(!updated.isActive)
        let request = try #require(net.requests.first)
        #expect(request.httpMethod == "PATCH" && request.path == "/api/users/a1")
        #expect(Set(request.bodyJSON.keys) == ["isActive"])
    }

    /// A restriction set elsewhere since the list loaded must survive: the server keeps what isn't sent.
    @MainActor @Test func theDownloadSwitchSendsNothingElse() async throws {
        let net = FakeTransport { request in
            HTTPResponse(status: 200, body: try Fixture.data(request.httpMethod == "PATCH" ? "user-update" : "users"))
        }
        let model = UsersModel(api: client(net), myID: "admin-id")
        await model.load()
        await model.setDownload(false, for: model.users[1])
        let sent = try #require(net.requests.first { $0.httpMethod == "PATCH" })
        #expect(Set(sent.bodyJSON.keys) == ["permissions"])
        let permissions = try #require(sent.bodyJSON["permissions"] as? [String: Any])
        #expect(Set(permissions.keys) == ["download"])
        #expect(permissions["download"] as? Bool == false)
    }

    @Test func deletes() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data()) }
        try await client(net).deleteUser("a1")
        #expect(net.requests.first?.httpMethod == "DELETE")
        #expect(net.requests.first?.path == "/api/users/a1")
    }
}

final class FakeUserAPI: UserAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var accounts: [ServerUser]
    var refuseCreate = false

    init() throws {
        accounts = try JSONDecoder().decode(Wrapper.self, from: try Fixture.data("users")).users
    }

    private struct Wrapper: Decodable { let users: [ServerUser] }
    var calls: [String] { lock.withLock { log } }

    func users() async throws -> [ServerUser] { lock.withLock { accounts } }
    func listeningUserIDs(now: Date) async throws -> Set<String> { [accounts[1].id] }

    func createUser(_ user: NewUser) async throws -> ServerUser {
        if refuseCreate { throw ABSError.server(400) }
        lock.withLock { log.append("create \(user.username) \(user.type.rawValue) download=\(user.permissions.download)") }
        return try JSONDecoder().decode(UserWrapper.self, from: try Fixture.data("user-create")).user
    }

    private struct UserWrapper: Decodable { let user: ServerUser }

    func updateUser(_ id: String, _ change: UserChange) async throws -> ServerUser {
        let current = lock.withLock { () -> ServerUser? in
            log.append("update \(id)")
            return accounts.first { $0.id == id }
        }
        return try current ?? JSONDecoder().decode(UserWrapper.self, from: try Fixture.data("user-update")).user
    }

    func deleteUser(_ id: String) async throws {
        lock.withLock { log.append("delete \(id)") }
    }
}

@MainActor
struct UsersModelTests {
    @Test func listsRootFirstAndWhoIsListening() async throws {
        let api = try FakeUserAPI()
        let model = UsersModel(api: api, myID: "someone-else")
        await model.load()
        #expect(model.users.map(\.username) == ["root", "demo"])
        #expect(model.listening == [model.users[1].id])
    }

    @Test func rootCantBeChangedByAnAdminOrDeleted() async throws {
        let api = try FakeUserAPI()
        let model = UsersModel(api: api, myID: "admin-id")
        await model.load()
        let root = model.users[0]
        #expect(!model.iAmRoot)
        #expect(!model.canEdit(root) && !model.canDelete(root) && !model.canChangeTypeOrActive(root))
        await model.delete(root)
        await model.setActive(false, for: root)
        #expect(await model.resetPassword("new", for: root) == false)
        #expect(api.calls.isEmpty)
    }

    @Test func rootCanChangeRootsPasswordButNotDeleteIt() async throws {
        let api = try FakeUserAPI()
        let first = UsersModel(api: api, myID: "")
        await first.load()
        let model = UsersModel(api: api, myID: first.users[0].id)
        await model.load()
        #expect(model.iAmRoot)
        #expect(model.canEdit(model.users[0]) && !model.canDelete(model.users[0]))
        #expect(await model.resetPassword("new", for: model.users[0]))
    }

    @Test func nobodyDeletesOrSwitchesOffThemselves() async throws {
        let api = try FakeUserAPI()
        let model = UsersModel(api: api, myID: "")
        await model.load()
        let me = model.users[1]
        let mine = UsersModel(api: api, myID: me.id)
        await mine.load()
        #expect(!mine.canDelete(me) && !mine.canChangeTypeOrActive(me) && mine.canEdit(me))
        await mine.delete(me)
        #expect(api.calls.isEmpty)
    }

    @Test func addsAnAccount() async throws {
        let api = try FakeUserAPI()
        let model = UsersModel(api: api, myID: "admin-id")
        await model.load()
        #expect(await model.add(username: "  ", password: "pw", type: .user, canDownload: true) == false)
        #expect(model.error == "Enter a username and a password.")
        #expect(await model.add(username: "reader", password: "pw", type: .user, canDownload: false))
        #expect(api.calls == ["create reader user download=false"])
        #expect(model.users.map(\.username) == ["root", "demo", "reader"])
        #expect(await model.add(username: "x", password: "pw", type: .root, canDownload: true) == false)
        api.refuseCreate = true
        #expect(await model.add(username: "demo", password: "pw", type: .user, canDownload: true) == false)
        #expect(model.error == "That username is taken.")
    }

    @Test func changesAndDeletesAnAccount() async throws {
        let api = try FakeUserAPI()
        let model = UsersModel(api: api, myID: "admin-id")
        await model.load()
        let demo = model.users[1]
        await model.setActive(false, for: demo)
        await model.setDownload(false, for: demo)
        #expect(await model.resetPassword("fresh", for: demo))
        await model.delete(demo)
        #expect(api.calls == ["update \(demo.id)", "update \(demo.id)", "update \(demo.id)", "delete \(demo.id)"])
        #expect(model.users.map(\.username) == ["root"])
    }
}
