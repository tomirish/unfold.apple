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

    /// Deleting before adding would lose the only refresh token if the add failed.
    @Test func savingAgainChangesTheSameItem() throws {
        try store.save(credentials)
        defer { try? store.delete() }
        let first = try #require(store.reference())
        var changed = credentials
        changed.refreshToken = "r2"
        try store.save(changed)
        #expect(store.reference() == first)
        #expect(try store.load()?.refreshToken == "r2")
        #expect(store.accessibility() == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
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

    /// An id is the server's, and may have a line of its own in it. What came after it was the name of the file.
    @Test func anIdWithALineInItNamesNoFile() {
        let parsed = BackgroundDownloader.parse("b1|../../other/manifest.json|track-2.mp3")
        #expect(parsed?.bookID == "b1|../../other/manifest.json" && parsed?.fileName == "track-2.mp3")
        #expect(BackgroundDownloader.parse("|track-2.mp3") == nil && BackgroundDownloader.parse("b1|") == nil)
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

@MainActor
struct TypingTests {
    @Test func spaceBelongsToTheFieldBeingTypedIn() {
        let typing = Typing()
        #expect(!typing.isTyping)
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: nil)
        #expect(typing.isTyping)
        NotificationCenter.default.post(name: UITextField.textDidEndEditingNotification, object: nil)
        #expect(!typing.isTyping)
    }
}
