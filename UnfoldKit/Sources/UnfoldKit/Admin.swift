import Foundation
import Observation

/// An account on the server, as /api/users sends it, cut down to what the admin screens show.
public struct ServerUser: Decodable, Sendable, Equatable, Identifiable {
    public struct Permissions: Codable, Sendable, Equatable {
        public var download: Bool
        public var update: Bool
        public var delete: Bool
        public var upload: Bool
        public var accessAllLibraries: Bool
        public var accessExplicitContent: Bool

        public init(download: Bool = true, update: Bool = false, delete: Bool = false, upload: Bool = false,
                    accessAllLibraries: Bool = true, accessExplicitContent: Bool = false) {
            self.download = download
            self.update = update
            self.delete = delete
            self.upload = upload
            self.accessAllLibraries = accessAllLibraries
            self.accessExplicitContent = accessExplicitContent
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            download = try c.decodeIfPresent(Bool.self, forKey: .download) ?? false
            update = try c.decodeIfPresent(Bool.self, forKey: .update) ?? false
            delete = try c.decodeIfPresent(Bool.self, forKey: .delete) ?? false
            upload = try c.decodeIfPresent(Bool.self, forKey: .upload) ?? false
            accessAllLibraries = try c.decodeIfPresent(Bool.self, forKey: .accessAllLibraries) ?? false
            accessExplicitContent = try c.decodeIfPresent(Bool.self, forKey: .accessExplicitContent) ?? false
        }
    }

    /// The one that moved last, from any device.
    public struct Session: Decodable, Sendable, Equatable {
        public let displayTitle: BookTitle?
        /// Milliseconds since 1970.
        public let updatedAt: Double?
    }

    public let id: String
    public let username: String
    public let type: AccountType
    public let isActive: Bool
    public let isLocked: Bool
    /// Milliseconds since 1970, or nil if they have never signed in.
    public let lastSeen: Double?
    public let permissions: Permissions
    /// Only the whole list has it, and no older server.
    fileprivate(set) public var latestSession: Session?

    enum CodingKeys: String, CodingKey { case id, username, type, isActive, isLocked, lastSeen, permissions, latestSession }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        type = AccountType(rawValue: try c.decode(String.self, forKey: .type)) ?? .user
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        lastSeen = try c.decodeIfPresent(Double.self, forKey: .lastSeen)
        permissions = try c.decodeIfPresent(Permissions.self, forKey: .permissions) ?? Permissions()
        latestSession = try c.decodeIfPresent(Lenient<Session>.self, forKey: .latestSession)?.value
    }

    /// When they listened last, as far as the server says.
    public var listenedAt: Date? { date(latestSession?.updatedAt) }

    /// When the server last heard of them. `lastSeen` alone can be days behind what they listened to.
    public var lastActivity: Date? { date([lastSeen, latestSession?.updatedAt].compactMap { $0 }.max()) }

    /// What is not as usual with the account.
    private var state: [String] { [isActive ? nil : "Off", isLocked ? "Locked" : nil].compactMap(\.self) }

    /// The line under the name in the list: "12 hours ago · Salt and Iron".
    public func line(isListening: Bool, now: Date = Date()) -> String {
        let when = isListening ? "Listening now" : lastActivity.map { AgoText.start($0, now: now) } ?? "Never signed in"
        return (state + [when, latestSession?.displayTitle?.wrappedValue ?? ""]).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The line under the name on their own page: "Admin · Listened 12 hours ago".
    public func heading(isListening: Bool, now: Date = Date()) -> String {
        let when = isListening ? "Listening now" : listenedAt.map { "Listened \(AgoText.words($0, now: now))" }
            ?? lastActivity.map { "Last seen \(AgoText.words($0, now: now))" } ?? "Never signed in"
        return ([type.title] + state + [when]).joined(separator: " · ")
    }
}

private func date(_ milliseconds: Double?) -> Date? { milliseconds.map { Date(timeIntervalSince1970: $0 / 1000) } }

/// "12 hours ago", "yesterday", "9 days ago", "last month".
enum AgoText {
    /// The system alone calls nine days two weeks, and 33 days two months. So no weeks, and only whole months and years count.
    static func words(_ date: Date, now: Date) -> String {
        // The server's clock may be ahead of this one: nothing was "in 5 seconds".
        let date = min(date, now), past = Calendar.current.dateComponents([.year, .month], from: date, to: now)
        let whole = past.year ?? 0 > 0 ? DateComponents(year: -(past.year ?? 0)) : past.month ?? 0 > 0 ? DateComponents(month: -(past.month ?? 0)) : nil
        guard let whole else {
            return now.formatted(Date.AnchoredRelativeFormatStyle(anchor: date, allowedFields: [.day, .hour, .minute, .second], presentation: .named))
        }
        let words = RelativeDateTimeFormatter()
        words.dateTimeStyle = .named
        return words.localizedString(from: whole)
    }

    /// The same at the beginning of a line.
    static func start(_ date: Date, now: Date) -> String {
        let words = words(date, now: now)
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// A book on somebody's page, and how far they are in it.
public struct UserBook: Sendable, Equatable, Identifiable {
    public let id: String
    /// Nil when the server no longer has the book.
    public let title: String?
    /// The server often leaves it out.
    public let author: String?
    /// 0 to 1, of the audio or else of the ebook. Nil when the server doesn't say.
    public let part: Double?
    public let isFinished: Bool
    /// When it was finished, or heard or read last.
    public let at: Date?

    /// "77% · 12 hours ago", "Finished · 4 days ago"
    public func line(now: Date = Date()) -> String {
        // Begun is never 0%.
        let place = isFinished ? "Finished" : part.map { "\(max(1, Int($0 * 100)))%" } ?? "In Progress"
        return ([place] + [at.map { AgoText.words($0, now: now) }].compactMap(\.self)).joined(separator: " · ")
    }

    init?(_ row: UserProgress) {
        guard let id = row.libraryItemId, row.episodeId == nil else { return nil }
        let isFinished = row.isFinished ?? false, heard = [row.progress, row.ebookProgress].compactMap(\.self).first { $0 > 0 }
        // Taking Finished off a book leaves it with no place.
        guard isFinished || heard != nil || row.currentTime ?? 0 > 0 else { return nil }
        self.id = id
        self.isFinished = isFinished
        title = row.displayTitle?.wrappedValue
        author = row.displayAuthor
        part = heard.map { min(1, $0) }
        at = date(isFinished ? row.finishedAt ?? row.lastUpdate : row.lastUpdate)
    }

    /// The latest first, and each book once.
    static func all(_ rows: [UserProgress]) -> [UserBook] {
        var seen: Set<String> = []
        return rows.compactMap(UserBook.init).sorted { ($0.at ?? .distantPast, $1.id) > ($1.at ?? .distantPast, $0.id) }.filter { seen.insert($0.id).inserted }
    }
}

/// A place in a book of somebody else, as /api/users/<id> sends it.
struct UserProgress: Decodable {
    let libraryItemId: String?
    /// Of a podcast.
    let episodeId: String?
    let displayTitle: BookTitle?
    let displayAuthor: String?
    let currentTime: Double?
    /// 0 for an ebook that is only read.
    let progress: Double?
    let ebookProgress: Double?
    let isFinished: Bool?
    let finishedAt: Double?
    let lastUpdate: Double?
}

public enum AccountType: String, CaseIterable, Sendable, Codable {
    case root, admin, user, guest

    public var title: String {
        switch self {
        case .root: "Root"
        case .admin: "Admin"
        case .user: "User"
        case .guest: "Guest"
        }
    }

    /// The types an admin can give an account. Root is the server's first account, never given.
    public static let assignable: [AccountType] = [.admin, .user, .guest]
}

/// A new account. Audiobookshelf needs a username and a password.
public struct NewUser: Encodable, Sendable, Equatable {
    public var username: String
    public var password: String
    public var type: AccountType
    public var isActive = true
    public var permissions: ServerUser.Permissions

    public init(username: String, password: String, type: AccountType = .user,
                permissions: ServerUser.Permissions = ServerUser.Permissions()) {
        self.username = username
        self.password = password
        self.type = type
        self.permissions = permissions
    }
}

/// A change to an account: only the fields set are sent.
public struct UserChange: Encodable, Sendable, Equatable {
    /// The server keeps the permissions that are left out, so a switch sends only its own.
    public struct Permissions: Encodable, Sendable, Equatable {
        public var download: Bool

        public init(download: Bool) {
            self.download = download
        }
    }

    public var type: AccountType?
    public var isActive: Bool?
    public var password: String?
    public var permissions: Permissions?

    public init(type: AccountType? = nil, isActive: Bool? = nil, password: String? = nil,
                permissions: Permissions? = nil) {
        self.type = type
        self.isActive = isActive
        self.password = password
        self.permissions = permissions
    }
}

public protocol UserAPI: Sendable {
    func users() async throws -> [ServerUser]
    /// Who was listening in the last two minutes.
    func listeningUserIDs(now: Date) async throws -> Set<String>
    func createUser(_ user: NewUser) async throws -> ServerUser
    func updateUser(_ id: String, _ change: UserChange) async throws -> ServerUser
    func deleteUser(_ id: String) async throws
    /// Their books, the latest first.
    func books(ofUser id: String) async throws -> [UserBook]
    /// All the time they listened, in seconds.
    func secondsListened(byUser id: String) async throws -> Double
}

private struct UsersResponse: Decodable { let users: [ServerUser] }
private struct UserResponse: Decodable { let user: ServerUser }
private struct UserBooksResponse: Decodable { let mediaProgress: [Lenient<UserProgress>] }
private struct ListenedResponse: Decodable { let totalTime: Double }
/// `usersOnline` in the same answer only means a web page is open somewhere, so it is left alone.
private struct OnlineResponse: Decodable {
    struct Session: Decodable {
        let userId: String
        let updatedAt: Double?
    }
    let openSessions: [Lenient<Session>]
}

extension ABSClient: UserAPI {
    public func users() async throws -> [ServerUser] {
        try decode(UsersResponse.self, try await get("api/users", query: [URLQueryItem(name: "include", value: "latestSession")])).users
    }

    /// The server keeps a paused session open for a day or more, so only those that moved lately
    /// count. Listening with no connection never shows here.
    public func listeningUserIDs(now: Date) async throws -> Set<String> {
        let sessions = try decode(OnlineResponse.self, try await get("api/users/online")).openSessions.compactMap(\.value)
        let since = (now.timeIntervalSince1970 - 120) * 1000
        return Set(sessions.filter { $0.updatedAt ?? 0 >= since }.map(\.userId))
    }

    public func createUser(_ user: NewUser) async throws -> ServerUser {
        try decode(UserResponse.self, try await post("api/users", json: user)).user
    }

    public func updateUser(_ id: String, _ change: UserChange) async throws -> ServerUser {
        try decode(UserResponse.self, try await send("PATCH", "api/users/\(id)", body: change)).user
    }

    public func deleteUser(_ id: String) async throws {
        _ = try await send("DELETE", "api/users/\(id)")
    }

    public func books(ofUser id: String) async throws -> [UserBook] {
        UserBook.all(try decode(UserBooksResponse.self, try await get("api/users/\(id)")).mediaProgress.compactMap(\.value))
    }

    public func secondsListened(byUser id: String) async throws -> Double {
        try decode(ListenedResponse.self, try await get("api/users/\(id)/listening-stats")).totalTime
    }
}

/// What somebody listened to, for their page. Each page has its own, so nobody's books are ever on another's, and nothing
/// of it is kept on this device.
@MainActor
@Observable
public final class UserListening {
    /// Nil until the server told.
    public private(set) var books: [UserBook]?
    public private(set) var seconds: Double?
    public private(set) var error: ABSError?

    private let api: any UserAPI
    private let userID: String

    fileprivate init(api: any UserAPI, userID: String) {
        self.api = api
        self.userID = userID
    }

    public var finished: Int { books?.count(where: \.isFinished) ?? 0 }
    public var inProgress: Int { (books?.count ?? 0) - finished }

    /// The time takes the server longer than the books, which don't wait for it. Without it they are still there.
    public func load() async {
        async let time = api.secondsListened(byUser: userID)
        do {
            books = try await api.books(ofUser: userID)
            error = nil
        } catch is CancellationError {
            // The page went away: nothing to say.
        } catch {
            self.error = error as? ABSError ?? .server(0)
        }
        if let time = try? await time { seconds = time }
    }
}

/// The Users screen for admins: who has an account, who listened last and to what, and the changes an
/// admin may make. The server refuses the rest too; these rules keep the buttons honest.
@MainActor
@Observable
public final class UsersModel {
    public private(set) var users: [ServerUser] = []
    public private(set) var listening: Set<String> = []
    public private(set) var error: String?
    public private(set) var isLoading = false

    private let api: any UserAPI
    private let me: String

    public init(api: any UserAPI, myID: String) {
        self.api = api
        self.me = myID
    }

    /// Whether the signed-in person is the server's root account, read from the list.
    public var iAmRoot: Bool { users.first { $0.id == me }?.type == .root }

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let now = api.listeningUserIDs(now: Date())
            let found = try await api.users()
            listening = (try? await now) ?? []
            users = found.sorted { order($0) < order($1) }
            error = nil
        } catch is CancellationError {
            // The screen went away: nothing to say.
        } catch {
            self.error = "Couldn't load the accounts."
        }
    }

    /// Only root can change root; nobody changes their own type or switches themselves off here.
    public func canEdit(_ user: ServerUser) -> Bool {
        user.type != .root || iAmRoot
    }

    public func canChangeTypeOrActive(_ user: ServerUser) -> Bool {
        user.type != .root && user.id != me
    }

    public func canDelete(_ user: ServerUser) -> Bool {
        user.type != .root && user.id != me
    }

    @discardableResult
    public func add(username: String, password: String, type: AccountType, canDownload: Bool) async -> Bool {
        let name = username.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !password.isEmpty else {
            error = "Enter a username and a password."
            return false
        }
        guard AccountType.assignable.contains(type) else { return false }
        var permissions = ServerUser.Permissions()
        permissions.download = canDownload
        if type == .admin {
            permissions = ServerUser.Permissions(download: true, update: true, delete: true, upload: true,
                                                 accessAllLibraries: true, accessExplicitContent: true)
        }
        do {
            let made = try await api.createUser(NewUser(username: name, password: password, type: type, permissions: permissions))
            users = (users + [made]).sorted { order($0) < order($1) }
            error = nil
            return true
        } catch ABSError.server(400) {
            error = "That username is taken."
        } catch {
            self.error = "Couldn't add the account."
        }
        return false
    }

    public func setActive(_ active: Bool, for user: ServerUser) async {
        guard canChangeTypeOrActive(user) else { return }
        await change(user, UserChange(isActive: active))
    }

    public func setType(_ type: AccountType, for user: ServerUser) async {
        guard canChangeTypeOrActive(user), AccountType.assignable.contains(type) else { return }
        await change(user, UserChange(type: type))
    }

    public func setDownload(_ allowed: Bool, for user: ServerUser) async {
        guard canEdit(user) else { return }
        await change(user, UserChange(permissions: UserChange.Permissions(download: allowed)))
    }

    @discardableResult
    public func resetPassword(_ password: String, for user: ServerUser) async -> Bool {
        guard canEdit(user), !password.isEmpty else { return false }
        return await change(user, UserChange(password: password))
    }

    public func delete(_ user: ServerUser) async {
        guard canDelete(user) else { return }
        do {
            try await api.deleteUser(user.id)
            users.removeAll { $0.id == user.id }
            error = nil
        } catch {
            self.error = "Couldn't delete \(user.username)."
        }
    }

    public func listening(of userID: String) -> UserListening { UserListening(api: api, userID: userID) }

    @discardableResult
    private func change(_ user: ServerUser, _ change: UserChange) async -> Bool {
        do {
            var updated = try await api.updateUser(user.id, change)
            if let at = users.firstIndex(where: { $0.id == user.id }) {
                // The answer to a change leaves it out.
                updated.latestSession = users[at].latestSession
                users[at] = updated
            }
            error = nil
            return true
        } catch {
            self.error = "Couldn't change \(user.username)."
            return false
        }
    }

    /// Who is listening, then who did last, and at the end who was never there. Then by name.
    private func order(_ user: ServerUser) -> (Double, String) {
        let last = listening.contains(user.id) ? .infinity : user.lastActivity?.timeIntervalSince1970 ?? -.infinity
        return (-last, user.username.lowercased())
    }
}
