import Foundation
import Testing
@testable import UnfoldKit

@MainActor
struct PlaybackSettingsTests {
    private let defaults = UserDefaults(suiteName: "unfold-settings-\(UUID().uuidString)")!

    @Test func beginsAsUnfoldAlwaysWas() {
        let settings = PlaybackSettings(defaults: defaults)
        #expect(settings.skipBack == 15 && settings.skipForward == 30)
        #expect(settings.newBookSpeed == 1)
        #expect(settings.rewinds && !settings.isBarLocked)
    }

    @Test func areKept() {
        let first = PlaybackSettings(defaults: defaults)
        first.skipBack = 10
        first.skipForward = 45
        first.newBookSpeed = 1.25
        first.rewinds = false
        first.isBarLocked = true
        let again = PlaybackSettings(defaults: defaults)
        #expect(again.skipBack == 10 && again.skipForward == 45 && again.newBookSpeed == 1.25)
        #expect(!again.rewinds && again.isBarLocked)
    }

    /// A length with no symbol, or a speed the menu doesn't have, can only come from a damaged file.
    @Test func whatIsNoChoiceIsLeftAlone() {
        defaults.set(7, forKey: "skipBack")
        defaults.set(0, forKey: "skipForward")
        defaults.set(99.0, forKey: "newBookSpeed")
        let settings = PlaybackSettings(defaults: defaults)
        #expect(settings.skipBack == 15 && settings.skipForward == 30 && settings.newBookSpeed == 1)
    }
}

/// Which speed a book opens with.
@MainActor
struct NewBookSpeedTests {
    private let clock = TestClock()
    private let server: FakeServer
    private let phone: Phone

    init() {
        server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        phone = Phone(server, clock)
        phone.settings.newBookSpeed = 1.25
    }

    @Test func aBookNeverStartedTakesIt() async {
        await phone.player.play("book")
        #expect(phone.player.speed == 1.25 && phone.engine.rate == 1.25)
        await phone.hear(30)
        // Another speed for new books changes nothing here: this one is under way.
        phone.settings.newBookSpeed = 2
        await phone.relaunch()
        await phone.player.play("book")
        #expect(phone.player.elapsed > 0 && phone.player.speed == 1.25)
    }

    /// Every book heard before this setting came has a place, and no speed written down if it was 1.
    @Test func aBookUnderWayWithNoSpeedOfItsOwnStaysAtOne() async {
        server.set(11400, in: "book")
        await phone.player.play("book")
        #expect(phone.player.speed == 1)
    }

    /// The server opens it at its place, and is too slow to tell more.
    @Test func aBookUnderWayIsNotNewWhenTheServerIsSlow() async {
        server.set(11400, in: "book")
        server.slow = [.place]
        await phone.player.play("book")
        #expect(phone.player.elapsed == 11400 && phone.player.speed == 1)
    }

    @Test func aFinishedBookHeardAgainIsNotNew() async {
        server.set(72000, in: "book", finished: true)
        await phone.player.play("book")
        #expect(phone.player.elapsed == 0 && phone.player.speed == 1)
    }

    /// Setting 1 used to forget the speed, and the book would have changed to the one for new books.
    @Test func oneIsASpeedOfItsOwn() async {
        await phone.player.play("book")
        phone.player.setSpeed(1)
        await phone.player.stop()
        await phone.player.play("book")
        #expect(phone.player.speed == 1)
    }

    @Test func aSpeedKeptFromBeforeStays() async {
        let defaults = UserDefaults(suiteName: "unfold-speeds-\(UUID().uuidString)")!
        defaults.set(["old": 1.75], forKey: "bookSpeeds")
        let speeds = BookSpeeds(defaults: defaults)
        #expect(speeds.speed(for: "old") == 1.75 && speeds.speed(for: "other") == 1)
        speeds.set(1, for: "other")
        #expect(speeds.remembered(for: "other") == 1 && speeds.remembered(for: "third") == nil)
    }
}

@MainActor
struct SkipLengthTests {
    @Test func theButtonsGoAsFarAsTheSettingsSay() async {
        let rig = PlayerRig()
        rig.api.startAt = 60
        let player = rig.player()
        await player.play("book")
        player.skipForward()
        #expect(player.elapsed == 90)
        player.skipBack()
        #expect(player.elapsed == 75)
        rig.settings.skipBack = 10
        rig.settings.skipForward = 45
        player.skipForward()
        #expect(player.elapsed == 120)
        player.skipBack()
        #expect(player.elapsed == 110)
    }

    @Test func aLockedBarMovesNothingAndTheButtonsStillDo() async {
        let rig = PlayerRig()
        rig.api.startAt = 60
        let player = rig.player()
        await player.play("book")
        rig.settings.isBarLocked = true
        player.slide(to: 100, in: player.chapterSpan)
        player.slide(to: 10, in: nil)
        #expect(player.elapsed == 60 && rig.engine.seeks.isEmpty)
        player.skipForward()
        player.nextChapter()
        #expect(player.elapsed == 110)
        rig.settings.isBarLocked = false
        player.slide(to: 120, in: player.chapterSpan)
        #expect(player.elapsed == 120)
    }
}
