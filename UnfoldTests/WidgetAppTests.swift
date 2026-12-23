import Foundation
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// The small server, with a cover for every book.
private struct CoverServer: HTTPTransport {
    let server: SmallServer
    let picture: Data

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        guard request.url?.path().hasSuffix("/cover") == true else { return try await server.send(request) }
        return HTTPResponse(status: 200, body: picture)
    }
}

/// What the app writes for its widgets, event by event.
@MainActor
struct WidgetAppTests {
    private let server = SmallServer()
    private let folder = WidgetFolder(root: FileManager.default.temporaryDirectory.appending(path: "Widget \(UUID().uuidString)"))
    private final class Reloads { var count = 0 }
    private let reloads = Reloads()

    private func world(_ store: any SecretStore = InMemorySecretStore(person())) -> (AppModel, WidgetBridge, () -> SilentEngine?) {
        final class Made { var engine: SilentEngine? }
        let made = Made(), reloads = self.reloads
        BookSpeeds().set(1, for: "b1")
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 700, height: 900)).jpegData(withCompressionQuality: 0.8) { _ in }
        let downloads = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: store, transport: CoverServer(server: server, picture: picture), downloadStore: downloads) {
            let engine = SilentEngine()
            made.engine = engine
            return engine
        }
        let bridge = WidgetBridge(app: app, folder: folder, reload: { reloads.count += 1 })
        return (app, bridge, { made.engine })
    }

    private var book: WidgetBook? { folder.read()?.book }

    private func becomes(_ check: () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if check() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return check()
    }

    @Test func signedOutUntilSomeoneSignsIn() async {
        let (app, bridge, _) = world(InMemorySecretStore())
        bridge.follow()
        #expect(folder.read() == nil)
        await app.start()
        #expect(await becomes { folder.read() == .signedOut })
        await app.finishSignIn(person())
        #expect(await becomes { folder.read() == .nothingStarted })
        await app.library?.load()
        #expect(await becomes { book?.id == "b1" })
        #expect(book?.title == "Three Parts" && book?.author == "Ben Example" && book?.place == 5000 && book?.isPlaying == false)
    }

    @Test func playPauseAndASkipAreWritten() async throws {
        let (app, bridge, engine) = world()
        bridge.follow()
        await app.start()
        let player = try #require(app.player)
        await player.play("b1")
        #expect(await becomes { book?.isPlaying == true })
        #expect(reloads.count > 0)
        engine()?.reach(5400)
        player.skip(by: 900)
        #expect(await becomes { (book?.place ?? 0) > 5800 })
        player.setSpeed(1.5)
        #expect(await becomes { book?.speed == 1.5 })
        await player.pause()
        #expect(await becomes { book?.isPlaying == false })
        BookSpeeds().set(1, for: "b1")
    }

    @Test func anotherBookTakesTheFirstOnesPlace() async throws {
        let (app, bridge, _) = world()
        bridge.follow()
        await app.start()
        await app.player?.play("b1")
        #expect(await becomes { folder.cover(for: "b1") != nil })
        await app.player?.play("b2")
        #expect(await becomes { book?.id == "b2" && book?.title == "Another Book" && book?.isPlaying == true })
        #expect(folder.cover(for: "b1") == nil)
        #expect(await becomes { folder.cover(for: "b2") != nil })
    }

    @Test func aFinishedBookLeavesTheWidget() async throws {
        let (app, bridge, engine) = world()
        bridge.follow()
        await app.start()
        await app.library?.load()
        let player = try #require(app.player)
        await player.play("b1")
        engine()?.reach(35_995)
        await player.tick()
        #expect(await becomes { (book?.place ?? 0) > 35_000 })
        await player.handle(.trackEnded(0))
        #expect(await becomes { folder.read() == .nothingStarted })
    }

    @Test func theCoverIsSmall() async throws {
        let (app, bridge, _) = world()
        bridge.follow()
        await app.start()
        await app.library?.load()
        #expect(await becomes { folder.cover(for: "b1") != nil })
        let picture = try #require(folder.cover(for: "b1").flatMap(UIImage.init(data:))?.cgImage)
        #expect(picture.width == 480 && picture.height == 480)
    }

    /// The button on a widget with Unfold not running: the account is opened, and the file is
    /// ready when the intent returns, which is when the system draws the widgets again.
    @Test func theWidgetsButtonPlaysFromAColdStart() async {
        let (_, bridge, engine) = world()
        await bridge.play("b1")
        #expect(engine()?.isPlaying == true)
        #expect(book?.isPlaying == true && book?.id == "b1")
        await bridge.pause()
        #expect(engine()?.isPlaying == false && book?.isPlaying == false)
    }

    @Test func playWithNoConnectionSaysWhyAndKeepsTheBook() async throws {
        let written = WidgetBook(id: "b1", title: "Three Parts", author: "Ben Example", place: 5000, duration: 36_000, speed: 1,
                                 isPlaying: true, written: .now, failure: nil)
        try folder.write(.book(written))
        server.loseSignal()
        let (_, bridge, _) = world()
        await bridge.play("b1")
        #expect(book?.failure == "No connection")
        #expect(book?.isPlaying == false && book?.place == 5000 && book?.title == "Three Parts")
        server.loseSignal(false)
        await bridge.play("b1")
        #expect(book?.failure == nil && book?.isPlaying == true)
    }

    /// The widget said "No connection" on while the book played from the app or the car.
    @Test func playingFromTheAppClearsWhatTheWidgetCouldNotDo() async throws {
        let (app, bridge, _) = world()
        await app.start()
        await app.library?.load()
        server.loseSignal(true)
        await bridge.play("b1")
        #expect(book?.failure == "No connection")
        server.loseSignal(false)
        await app.player?.play("b1")
        bridge.update()
        #expect(book?.failure == nil && book?.isPlaying == true)
        await app.player?.pause()
        bridge.update()
        #expect(book?.failure == nil && book?.isPlaying == false)
    }

    @Test func comingToTheFrontAlwaysWrites() async {
        let (app, bridge, _) = world()
        await app.start()
        await app.library?.load()
        bridge.update()
        let before = reloads.count
        bridge.update()
        #expect(reloads.count == before)
        bridge.update(always: true)
        #expect(reloads.count > before)
    }

    /// The system can start Unfold before the first unlock, when the widget's file can't be read either.
    @Test func theBookIsStillThereOnceThePhoneIsUnlocked() async throws {
        let store = LockedStore()
        let (app, bridge, _) = world(store)
        await app.start()
        bridge.update()
        #expect(folder.read() == nil)
        try folder.write(.book(WidgetBook(id: "b7", title: "Tidewater", author: "", place: 60, duration: 600, speed: 1, isPlaying: true, written: .now)))
        store.unlock()
        await app.start()
        bridge.update()
        #expect(book?.id == "b7" && book?.isPlaying == false)
    }

    @Test func aLockedPhoneLeavesTheWidgetAlone() async throws {
        try folder.write(.nothingStarted)
        let (app, bridge, _) = world(LockedStore())
        bridge.follow()
        await app.start()
        bridge.update(always: true)
        #expect(folder.read() == .nothingStarted)
    }

    @Test func signingOutEmptiesIt() async throws {
        let (app, bridge, _) = world()
        bridge.follow()
        await app.start()
        await app.player?.play("b1")
        #expect(await becomes { folder.cover(for: "b1") != nil })
        // The server never answers the last calls, and the widget is empty before that is over.
        server.hang()
        async let leaving: Void = app.signOut()
        let clock = ContinuousClock.now
        #expect(await becomes { folder.read() == .signedOut })
        #expect(ContinuousClock.now - clock < .seconds(2))
        await leaving
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.root.path(percentEncoded: false)) == ["widget.json"])
        #expect(folder.read() == .signedOut)
    }

    /// Nothing of the account is ever in the shared folder, whatever happens.
    @Test func noTokenAddressOrNameIsWritten() async throws {
        let (app, bridge, _) = world()
        bridge.follow()
        var seen = Data()
        func look() throws {
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.root.path(percentEncoded: false)) where name.hasSuffix("json") {
                seen += try Data(contentsOf: folder.root.appending(path: name))
            }
        }
        await app.start()
        await app.library?.load()
        #expect(await becomes { book != nil })
        try look()
        await bridge.play("b1")
        try look()
        server.loseSignal()
        await bridge.play("b2")
        try look()
        let text = String(decoding: seen, as: UTF8.self)
        #expect(text.contains("Three Parts"))
        let who = person()
        for secret in [who.accessToken, who.refreshToken, who.userID, who.username, "books.example.com", "http"] {
            #expect(!text.contains(secret), "\(secret) was written")
        }
    }
}

/// The App Group is shared; the sign-in is not.
struct WidgetPrivacyTests {
    @Test func theAppAndItsWidgetsShareAFolder() {
        #expect(WidgetFolder.shared() != nil)
    }

    @Test func theSignInStaysWithTheApp() throws {
        let store = KeychainSecretStore(service: "net.tomirish.unfold.tests.\(UUID().uuidString)")
        try store.save(person())
        defer { try? store.delete() }
        #expect(try #require(store.accessGroup()).contains(WidgetFolder.group) == false)
    }

    @Test func aLinkFromAnotherSchemeOpensNothing() throws {
        let link = try #require(WidgetLink.url(for: "li_1 & 2"))
        #expect(WidgetLink.bookID(in: link) == "li_1 & 2")
        #expect(WidgetLink.bookID(in: try #require(URL(string: "https://book?id=b1"))) == nil)
        #expect(WidgetLink.bookID(in: try #require(URL(string: "unfold://other?id=b1"))) == nil)
    }
}
