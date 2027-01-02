import Foundation
import Testing
@testable import UnfoldKit

private func client(_ net: FakeTransport) -> ABSClient {
    ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net),
              transport: net)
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

    /// `lastSeen` was ten days old for somebody who had listened half a day before.
    @Test func theLastActivityIsTheLaterOfTheTwo() async throws {
        let now = Date(timeIntervalSince1970: 1_000_000), hour = 3_600_000.0, at = 1_000_000_000.0
        let net = FakeTransport { _ in
            HTTPResponse(status: 200, body: Data("""
            {"users":[
            {"id":"u1","username":"ada","type":"admin","lastSeen":\(at - 240 * hour),"latestSession":{"id":"s1","libraryItemId":"b1","displayTitle":"Salt and Iron (Unabridged)","displayAuthor":"Mara Quinn","updatedAt":\(at - 12 * hour)}},
            {"id":"u2","username":"ben","type":"user","lastSeen":\(at - 2 * hour),"latestSession":{"displayTitle":"Copper Sky","updatedAt":\(at - 72 * hour)}},
            {"id":"u3","username":"cy","type":"guest","lastSeen":\(at - 72 * hour),"latestSession":null},
            {"id":"u4","username":"di","type":"user","lastSeen":null,"latestSession":{"displayTitle":null,"updatedAt":\(at - 3 * hour)}},
            {"id":"u5","username":"eli","type":"user","isActive":false,"isLocked":true},
            {"id":"u6","username":"fay","type":"user","lastSeen":\(at + 5000),"latestSession":{"displayTitle":7,"updatedAt":"odd"}}
            ]}
            """.utf8))
        }
        let users = try await client(net).users()
        #expect(net.requests.first?.url?.query() == "include=latestSession")
        #expect(users.map { $0.line(isListening: false, now: now) } == [
            "12 hours ago · Salt and Iron", "2 hours ago · Copper Sky", "3 days ago", "3 hours ago", "Off · Locked · Never signed in", "Now",
        ])
        #expect(users.map { $0.heading(isListening: false, now: now) } == [
            "Admin · Listened 12 hours ago", "User · Listened 3 days ago", "Guest · Last seen 3 days ago", "User · Listened 3 hours ago",
            "User · Off · Locked · Never signed in", "User · Last seen now",
        ])
        #expect(users[0].line(isListening: true, now: now) == "Listening now · Salt and Iron")
        #expect(users[2].line(isListening: true, now: now) == "Listening now" && users[2].heading(isListening: true, now: now) == "Guest · Listening now")
    }

    @Test(arguments: [(0, "now"), (0.5, "12 hours ago"), (1, "yesterday"), (9, "9 days ago"), (25, "25 days ago"), (33, "last month"), (70, "2 months ago"),
                      (370, "last year"), (800, "2 years ago")] as [(Double, String)])
    func howLongAgoInWords(days: Double, words: String) {
        // January 1, 2027, at noon here.
        let now = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12)) ?? Date()
        #expect(AgoText.words(now - days * 86400, now: now) == words)
    }

    @Test func theBooksOfAUser() async throws {
        let now = Date(timeIntervalSince1970: 1_000_000), day = 86_400_000.0, at = 1_000_000_000.0
        let net = FakeTransport { _ in
            HTTPResponse(status: 200, body: Data("""
            {"id":"u1","username":"ada","mediaProgress":[
            {"id":"p1","libraryItemId":"b1","episodeId":null,"displayTitle":"Field Notes","displayAuthor":null,"duration":100,"currentTime":100,"progress":1,"isFinished":true,"finishedAt":\(at - 4 * day),"lastUpdate":\(at - 3 * day)},
            {"id":"p2","libraryItemId":"b2","episodeId":null,"displayTitle":"Salt and Iron (Unabridged)","displayAuthor":"Mara Quinn","duration":100,"currentTime":77,"progress":0.77,"isFinished":false,"finishedAt":null,"lastUpdate":\(at - day / 2)},
            {"id":"p3","libraryItemId":"gone","displayTitle":null,"isFinished":true,"finishedAt":\(at - 9 * day)},
            {"id":"p4","libraryItemId":"read","displayTitle":"Paper Winter","duration":0,"currentTime":0,"progress":0,"ebookLocation":"epubcfi(/6/8)","ebookProgress":0.35,"isFinished":false,"lastUpdate":\(at - 5 * day)},
            {"id":"p5","libraryItemId":"begun","displayTitle":"Thaw","duration":90000,"currentTime":20,"progress":0.0002,"isFinished":false,"lastUpdate":\(at - 6 * day)},
            {"id":"p6","libraryItemId":"odd","displayTitle":"Night Ferry","duration":null,"currentTime":20,"isFinished":false},
            {"id":"p7","libraryItemId":"untouched","displayTitle":"High Country","currentTime":0,"progress":0,"ebookProgress":null,"isFinished":false,"lastUpdate":\(at)},
            {"id":"p8","libraryItemId":"cast","episodeId":"e1","displayTitle":"An Episode","currentTime":5,"progress":0.5,"isFinished":false,"lastUpdate":\(at)},
            {"id":"p9","libraryItemId":"b2","displayTitle":"Salt and Iron","currentTime":10,"progress":0.1,"isFinished":false,"lastUpdate":\(at - 20 * day)},
            {"id":"p10","libraryItemId":null,"isFinished":true},
            {"id":"p11","libraryItemId":7}
            ]}
            """.utf8))
        }
        let books = try await client(net).books(ofUser: "u1")
        #expect(net.requests.map(\.path) == ["/api/users/u1"])
        #expect(books.map(\.id) == ["b2", "b1", "read", "begun", "gone", "odd"])
        #expect(books.map(\.title) == ["Salt and Iron", "Field Notes", "Paper Winter", "Thaw", nil, "Night Ferry"])
        #expect(books.map(\.author) == ["Mara Quinn", nil, nil, nil, nil, nil])
        #expect(books.map { $0.line(now: now) } == ["77% · 12 hours ago", "Finished · 4 days ago", "35% · 5 days ago", "1% · 6 days ago",
                                                    "Finished · 9 days ago", "In Progress"])
        #expect(books.map(\.part) == [0.77, 1, 0.35, 0.0002, nil, nil])
    }

    /// The answer has every day and book in it, of which only the sum is wanted.
    @Test func theHoursOfAUser() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data(#"{"totalTime":734400.5,"items":{"b1":7},"days":{"2026-12-30":"odd"}}"#.utf8)) }
        #expect(try await client(net).secondsListened(byUser: "u1") == 734400.5)
        #expect(net.requests.map(\.path) == ["/api/users/u1/listening-stats"])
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
        await model.setDownload(false, for: try #require(model.user("demo")))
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
    var refuseDelete = false
    /// What is told of each, and who can't be asked about.
    var books: [String: [UserBook]] = [:]
    var seconds: [String: Double] = [:]

    init(_ json: Data? = nil) throws {
        accounts = try JSONDecoder().decode(Wrapper.self, from: try json ?? Fixture.data("users")).users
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

    func books(ofUser id: String) async throws -> [UserBook] {
        guard let books = books[id] else { throw ABSError.offline }
        return books
    }

    func secondsListened(byUser id: String) async throws -> Double {
        guard let seconds = seconds[id] else { throw ABSError.offline }
        return seconds
    }

    func deleteUser(_ id: String) async throws {
        if refuseDelete { throw ABSError.server(500) }
        lock.withLock { log.append("delete \(id)") }
    }
}

private extension UsersModel {
    func user(_ name: String) -> ServerUser? { users.first { $0.username == name } }
}

@MainActor
struct UsersModelTests {
    /// Six accounts, in no order. The second one is listening.
    private nonisolated static let several = Data(#"""
    {"users":[{"id":"1","username":"Zoe","type":"root"},{"id":"2","username":"demo","type":"user","lastSeen":1000},
    {"id":"3","username":"ben","type":"user","lastSeen":9000,"latestSession":{"displayTitle":"Thaw","updatedAt":2000}},
    {"id":"4","username":"ada","type":"admin","lastSeen":3000,"latestSession":{"displayTitle":"Copper Sky","updatedAt":9500}},
    {"id":"5","username":"abe","type":"user","lastSeen":null},{"id":"6","username":"cy","type":"guest","lastSeen":5000}]}
    """#.utf8)

    @Test func whoListenedLastIsFirst() async throws {
        let model = UsersModel(api: try FakeUserAPI(Self.several), myID: "someone-else")
        await model.load()
        #expect(model.listening == ["2"])
        #expect(model.users.map(\.username) == ["demo", "ada", "ben", "cy", "abe", "Zoe"])
    }

    /// No older server says what was listened to, nor does the answer to a change.
    @Test func anOlderServerListsThemByWhenTheyWereSeen() async throws {
        let model = UsersModel(api: try FakeUserAPI(), myID: "someone-else")
        await model.load()
        #expect(model.users.map(\.username) == ["demo", "root"])
        #expect(model.users.map { $0.line(isListening: false) } == ["Never signed in", "Never signed in"])
    }

    @Test func aChangeKeepsWhatWasListenedTo() async throws {
        let net = FakeTransport { request in
            HTTPResponse(status: 200, body: request.httpMethod == "PATCH" ? Data(#"{"user":{"id":"4","username":"ada","type":"user","lastSeen":3000}}"#.utf8) : Self.several)
        }
        let model = UsersModel(api: client(net), myID: "1")
        await model.load()
        await model.setType(.user, for: try #require(model.user("ada")))
        #expect(model.user("ada")?.type == .user && model.user("ada")?.line(isListening: true) == "Listening now · Copper Sky")
    }

    private func book(_ id: String, isFinished: Bool) throws -> UserBook {
        let json = #"{"libraryItemId":"\#(id)","displayTitle":"Book \#(id)","currentTime":5,"progress":0.5,"isFinished":\#(isFinished),"lastUpdate":1000}"#
        return try #require(UserBook(JSONDecoder().decode(UserProgress.self, from: Data(json.utf8))))
    }

    @Test func eachPageHasItsOwnBooks() async throws {
        let api = try FakeUserAPI()
        api.books = ["1": [try book("a", isFinished: true), try book("b", isFinished: false), try book("c", isFinished: true)], "2": []]
        api.seconds = ["1": 7200, "2": 0]
        let model = UsersModel(api: api, myID: "me"), one = model.listening(of: "1"), two = model.listening(of: "2"), three = model.listening(of: "3")
        #expect(one.books == nil && one.seconds == nil)
        for page in [one, two, three] { await page.load() }
        #expect(one.books?.map(\.id) == ["a", "b", "c"] && one.finished == 2 && one.inProgress == 1 && one.seconds == 7200 && one.error == nil)
        #expect(two.books == [] && two.finished == 0 && two.seconds == 0 && two.error == nil)
        #expect(three.books == nil && three.seconds == nil && three.error == .offline)
    }

    @Test func theBooksAreThereWithoutTheHoursAndStayWhenARefreshFails() async throws {
        let api = try FakeUserAPI()
        api.books = ["1": [try book("a", isFinished: true)]]
        let page = UsersModel(api: api, myID: "me").listening(of: "1")
        await page.load()
        #expect(page.books?.count == 1 && page.seconds == nil && page.error == nil)
        api.books = [:]
        await page.load()
        #expect(page.books?.count == 1 && page.error == .offline)
    }

    @Test func anAccountThatCouldNotBeDeletedStays() async throws {
        let api = try FakeUserAPI()
        api.refuseDelete = true
        let model = UsersModel(api: api, myID: "admin-id")
        await model.load()
        await model.delete(try #require(model.user("demo")))
        #expect(model.user("demo") != nil && model.error == "Couldn't delete demo.")
    }

    @Test func rootCantBeChangedByAnAdminOrDeleted() async throws {
        let api = try FakeUserAPI()
        let model = UsersModel(api: api, myID: "admin-id")
        await model.load()
        let root = try #require(model.user("root"))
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
        let model = UsersModel(api: api, myID: try #require(first.user("root")).id)
        await model.load()
        #expect(model.iAmRoot)
        let root = try #require(model.user("root"))
        #expect(model.canEdit(root) && !model.canDelete(root))
        #expect(await model.resetPassword("new", for: root))
    }

    @Test func nobodyDeletesOrSwitchesOffThemselves() async throws {
        let api = try FakeUserAPI()
        let model = UsersModel(api: api, myID: "")
        await model.load()
        let me = try #require(model.user("demo"))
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
        #expect(model.users.map(\.username) == ["demo", "reader", "root"])
        #expect(await model.add(username: "x", password: "pw", type: .root, canDownload: true) == false)
        api.refuseCreate = true
        #expect(await model.add(username: "demo", password: "pw", type: .user, canDownload: true) == false)
        #expect(model.error == "That username is taken.")
    }

    @Test func changesAndDeletesAnAccount() async throws {
        let api = try FakeUserAPI()
        let model = UsersModel(api: api, myID: "admin-id")
        await model.load()
        let demo = try #require(model.user("demo"))
        await model.setActive(false, for: demo)
        await model.setDownload(false, for: demo)
        #expect(await model.resetPassword("fresh", for: demo))
        await model.delete(demo)
        #expect(api.calls == ["update \(demo.id)", "update \(demo.id)", "update \(demo.id)", "delete \(demo.id)"])
        #expect(model.users.map(\.username) == ["root"])
    }
}
