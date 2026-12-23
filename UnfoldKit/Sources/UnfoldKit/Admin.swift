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

    public let id: String
    public let username: String
    public let type: AccountType
    public let isActive: Bool
    public let isLocked: Bool
    /// Milliseconds since 1970, or nil if they have never signed in.
    public let lastSeen: Double?
    public let permissions: Permissions

    enum CodingKeys: String, CodingKey { case id, username, type, isActive, isLocked, lastSeen, permissions }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        type = AccountType(rawValue: try c.decode(String.self, forKey: .type)) ?? .user
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        lastSeen = try c.decodeIfPresent(Double.self, forKey: .lastSeen)
        permissions = try c.decodeIfPresent(Permissions.self, forKey: .permissions) ?? Permissions()
    }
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
}

private struct UsersResponse: Decodable { let users: [ServerUser] }
private struct UserResponse: Decodable { let user: ServerUser }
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
        try decode(UsersResponse.self, try await get("api/users")).users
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
}

/// The Users screen for admins: who has an account, who is listening now, and the changes an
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
            users = try await api.users().sorted { order($0) < order($1) }
            listening = (try? await api.listeningUserIDs(now: Date())) ?? []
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

    @discardableResult
    private func change(_ user: ServerUser, _ change: UserChange) async -> Bool {
        do {
            let updated = try await api.updateUser(user.id, change)
            if let at = users.firstIndex(where: { $0.id == user.id }) { users[at] = updated }
            error = nil
            return true
        } catch {
            self.error = "Couldn't change \(user.username)."
            return false
        }
    }

    /// Root first, then admins, then everyone else by name.
    private func order(_ user: ServerUser) -> (Int, String) {
        let rank = AccountType.allCases.firstIndex(of: user.type) ?? 9
        return (rank, user.username.lowercased())
    }
}
