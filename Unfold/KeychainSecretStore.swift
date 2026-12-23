import Foundation
import Security
import UnfoldKit

struct KeychainError: Error, Equatable {
    let status: OSStatus
}

/// The credentials, as one Keychain item on this device only.
///
/// Readable after first unlock, so a token refresh works while the phone is locked during
/// background listening. `ThisDeviceOnly`: never synced to iCloud Keychain or put in a backup.
struct KeychainSecretStore: SecretStore {
    let service: String

    init(service: String = "net.tomirish.unfold") {
        self.service = service
    }

    private var query: [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "credentials"]
        #if os(macOS)
        // The iOS-style keychain on the Mac, where the accessibility class below applies.
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    func load() throws -> Credentials? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        if status == errSecInteractionNotAllowed { throw SecretsLocked() }
        guard status == errSecSuccess, let data = found as? Data else { throw KeychainError(status: status) }
        return try JSONDecoder().decode(Credentials.self, from: data)
    }

    func save(_ credentials: Credentials) throws {
        let values: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(credentials),
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        // Changed in place: a delete and an add that failed would lose the only refresh token.
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    /// The saved item's own identity, which a delete and an add would change; for the test that pins it.
    func reference() -> Data? {
        var search = query
        search[kSecReturnPersistentRef as String] = true
        var found: CFTypeRef?
        return SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    /// The saved item's accessibility class, for the test that pins it.
    func accessibility() -> String? { attribute(kSecAttrAccessible) }

    /// Who can read the saved item, for the test that keeps the widgets out.
    func accessGroup() -> String? { attribute(kSecAttrAccessGroup) }

    private func attribute(_ name: CFString) -> String? {
        var search = query
        search[kSecReturnAttributes as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess,
              let attributes = found as? [String: Any] else { return nil }
        return attributes[name as String] as? String
    }
}
