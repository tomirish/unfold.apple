import Foundation
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

struct KeychainSecretStoreTests {
    private let store = KeychainSecretStore(service: "net.tomirish.unfold.tests.\(UUID().uuidString)")
    private let credentials = Credentials(server: try! ServerAddress(parsing: "books.example.com"), userID: "u1",
                                          username: "demo", isAdmin: false, accessToken: "a", refreshToken: "r")

    @Test func roundTripsAndDeletes() throws {
        #expect(try store.load() == nil)
        try store.save(credentials)
        #expect(try store.load() == credentials)
        var changed = credentials
        changed.accessToken = "a2"
        try store.save(changed)
        #expect(try store.load()?.accessToken == "a2")
        try store.delete()
        #expect(try store.load() == nil)
    }

    @Test func isThisDeviceOnlyAfterFirstUnlock() throws {
        try store.save(credentials)
        defer { try? store.delete() }
        #expect(store.accessibility() == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
    }
}

struct AssetTests {
    @Test func appHasAccentAndOnAccentColors() {
        #expect(UIColor(named: "AccentColor") != nil)
        #expect(UIColor(named: "OnAccent") != nil)
    }
}
