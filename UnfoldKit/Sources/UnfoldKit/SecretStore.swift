import Foundation

/// Where the signed-in credentials live. The app's is the Keychain.
public protocol SecretStore: Sendable {
    func load() throws -> Credentials?
    func save(_ credentials: Credentials) throws
    func delete() throws
}

/// The store can't be read yet: after a restart, until the device is first unlocked. It does not
/// mean that nobody is signed in.
public struct SecretsLocked: Error {
    public init() {}
}

/// For tests and previews: holds credentials in memory only.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Credentials?

    public init(_ credentials: Credentials? = nil) {
        stored = credentials
    }

    public func load() throws -> Credentials? {
        lock.withLock { stored }
    }

    public func save(_ credentials: Credentials) throws {
        lock.withLock { stored = credentials }
    }

    public func delete() throws {
        lock.withLock { stored = nil }
    }
}
