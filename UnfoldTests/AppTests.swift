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

struct CarPlaySetupTests {
    @Test func declaresTheCarPlayScene() throws {
        let manifest = try #require(Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any])
        let configurations = try #require(manifest["UISceneConfigurations"] as? [String: Any])
        let car = try #require((configurations["CPTemplateApplicationSceneSessionRoleApplication"] as? [[String: Any]])?.first)
        #expect(car["UISceneDelegateClassName"] as? String == "Unfold.CarPlaySceneDelegate")
        #expect(NSClassFromString("Unfold.CarPlaySceneDelegate") != nil)
    }
}

struct BackgroundDownloaderTests {
    @Test func readsWhichBookAndFileATaskIsFor() {
        #expect(BackgroundDownloader.parse("b1|track-2.mp3")?.bookID == "b1")
        #expect(BackgroundDownloader.parse("b1|track-2.mp3")?.fileName == "track-2.mp3")
        #expect(BackgroundDownloader.parse("nothing") == nil)
        #expect(BackgroundDownloader.parse(nil) == nil)
    }

    @Test func explainsARefusedDownload() {
        #expect(BackgroundDownloader.reason(for: 403).contains("allowed to download"))
        #expect(BackgroundDownloader.reason(for: 401).contains("Sign in"))
    }
}

struct DeviceSupportTests {
    @Test func runsOnIPhoneAndIPad() throws {
        let families = try #require(Bundle.main.object(forInfoDictionaryKey: "UIDeviceFamily") as? [Int])
        #expect(Set(families) == [1, 2])
    }

    @Test func turnsEveryWayOnIPadForMultitasking() throws {
        // The raw Info.plist: the bundle hides keys for the other kind of device.
        let url = try #require(Bundle.main.url(forResource: "Info", withExtension: "plist"))
        let plist = try #require(NSDictionary(contentsOf: url) as? [String: Any])
        let iPad = try #require(plist["UISupportedInterfaceOrientations~ipad"] as? [String])
        #expect(iPad.count == 4)
        #expect(Bundle.main.object(forInfoDictionaryKey: "UIRequiresFullScreen") as? Bool != true)
    }
}
