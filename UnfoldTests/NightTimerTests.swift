import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// The sleep timer that starts by itself: its settings, the notice in the player, and the car.
@MainActor
@Suite(.serialized)
struct NightTimerTests {
    private let defaults = UserDefaults(suiteName: "unfold-night-\(UUID().uuidString)")!
    private var settings: SleepSettings { SleepSettings(defaults: defaults) }

    private func show(_ page: some View, isDark: Bool = false) async throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = isDark ? .dark : .light
        window.rootViewController = UIHostingController(rootView: page.defaultAppStorage(defaults))
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1.5))
        return window
    }

    private func words(on window: UIWindow) throws -> String { try wordsSeen(on: window).replacing("\n", with: " ") }

    private func subviews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + subviews(type, in: $0) }
    }

    /// Everything VoiceOver can stop at.
    private func elements(in object: NSObject) -> [NSObject] {
        if object.isAccessibilityElement { return [object] }
        let inside = object.accessibilityElements as? [NSObject]
            ?? (0..<max(0, object.accessibilityElementCount() == NSNotFound ? 0 : object.accessibilityElementCount()))
                .compactMap { object.accessibilityElement(at: $0) as? NSObject }
        let views = (object as? UIView)?.subviews ?? []
        return (inside.isEmpty ? views : inside).flatMap { elements(in: $0) }
    }

    /// A book that plays at night, whatever the time of day: From and Until are the same.
    private func playing(minutes: Int = 30) async -> (Player, ABSClient) {
        settings.isNightOn = true
        settings.night = NightHours(from: 1320, until: 1320)
        settings.nightMinutes = minutes
        let net = SmallServer()
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let client = ABSClient(server: person().server, keeper: TokenKeeper(store: InMemorySecretStore(person()), transport: net), transport: net)
        let player = Player(api: OfflinePlayback(remote: client, local: client, store: store), engine: SilentEngine(),
                            device: DeviceInfo(deviceId: "test", clientVersion: "0", model: "iPhone"), sleepSettings: settings)
        await player.play("b1")
        return (player, client)
    }

    private func nowPlaying(_ player: Player, _ client: ABSClient) -> some View {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(nil), transport: SmallServer(), downloadStore: store) { SilentEngine() }
        return NowPlayingView(player: player, client: client).environment(app)
    }

    // MARK: Settings

    @Test(arguments: [true, false]) func theHoursShowOnceItIsOn(isDark: Bool) async throws {
        let window = try await show(PlainRows { NightTimerRows() }, isDark: isDark)
        defer { window.isHidden = true }
        let before = try words(on: window)
        #expect(before.localizedCaseInsensitiveContains("At Night") && before.contains("Start by Itself") && before.contains("Not with CarPlay")
            && before.contains("only Bluetooth"), "\(before)")
        #expect(!before.contains("Until") && !before.contains("Stop After"), "\(before)")
        let toggle = try #require(subviews(UISwitch.self, in: window).first)
        #expect(!toggle.isOn)
        toggle.setOn(true, animated: false)
        toggle.sendActions(for: .valueChanged)
        try await Task.sleep(for: .seconds(1))
        let after = try words(on: window)
        for word in ["From", "Until", "Stop After", "30 Minutes"] { #expect(after.contains(word), "\(word) in \(after)") }
        #expect(settings.isNightOn)
    }

    @Test func aTimeIsTheOneOnThePicker() async throws {
        settings.isNightOn = true
        settings.night = NightHours(from: 1395, until: 0)
        settings.nightMinutes = 0
        let window = try await show(PlainRows { NightTimerRows() })
        defer { window.isHidden = true }
        #expect(try words(on: window).contains("End of the Chapter"))
        let pickers = subviews(UIDatePicker.self, in: window).sorted { $0.convert(CGPoint.zero, to: nil).y < $1.convert(CGPoint.zero, to: nil).y }
        try #require(pickers.count == 2)
        #expect(pickers.map { $0.date.timeIntervalSince1970 } == [1395 * 60, 0] && pickers.allSatisfy { $0.timeZone?.secondsFromGMT() == 0 })
        pickers[1].date = Date(timeIntervalSince1970: 330 * 60)
        pickers[1].sendActions(for: .valueChanged)
        try await Task.sleep(for: .milliseconds(300))
        #expect(settings.night == NightHours(from: 1395, until: 330))
    }

    @Test func theLengthsHaveNames() {
        #expect(SleepSettings.nightLengths.map(NightTimerRows.label)
            == ["5 Minutes", "10 Minutes", "15 Minutes", "30 Minutes", "45 Minutes", "60 Minutes", "End of the Chapter"])
    }

    // MARK: The notice

    @Test(arguments: [true, false]) func thePlayerSaysSoForAWhile(isDark: Bool) async throws {
        let (player, client) = await playing()
        let window = try await show(nowPlaying(player, client), isDark: isDark)
        defer { window.isHidden = true }
        let seen = try words(on: window)
        #expect(seen.contains("Sleep timer on") && seen.contains("30 minutes, it's after 10") && seen.contains("Turn Off"), "\(seen)")
        let read = elements(in: window).compactMap(\.accessibilityLabel)
        #expect(read.contains("Sleep timer on") && read.contains { $0.hasPrefix("30 minutes, it's after 10") } && read.contains("Turn Off"), "\(read)")
        try await Task.sleep(for: .seconds(8))
        #expect(try !words(on: window).contains("Turn Off") && player.nightStart != nil && player.sleep != .off)
    }

    @Test func turnOffHoldsForTheNight() async throws {
        let (player, client) = await playing(minutes: 0)
        let window = try await show(nowPlaying(player, client))
        defer { window.isHidden = true }
        #expect(try words(on: window).contains("This chapter, it's after 10"))
        let button = try #require(elements(in: window).first { $0.accessibilityLabel == "Turn Off" })
        #expect(button.accessibilityActivate())
        try await Task.sleep(for: .seconds(1))
        #expect(player.sleep == .off && settings.turnedOffAt != nil)
        #expect(try !words(on: window).contains("Turn Off"))
        await player.pause()
        await player.resume()
        #expect(player.sleep == .off)
    }

    /// Started from the Lock Screen a while ago, it is no news.
    @Test func openedLaterThePlayerSaysNothing() async throws {
        let (player, client) = await playing()
        try await Task.sleep(for: .seconds(8))
        let window = try await show(nowPlaying(player, client))
        defer { window.isHidden = true }
        #expect(try !words(on: window).contains("Turn Off") && player.nightStart != nil)
    }

    @Test func theNoticeNamesTheTimeAsThePhoneDoes() async throws {
        let american = Locale(identifier: "en_US"), british = Locale(identifier: "en_GB")
        let (long, _) = await playing()
        let start = try #require(long.nightStart)
        #expect(NightNotice.reason(for: start, locale: american) == "30 minutes, it's after 10\u{202F}PM")
        #expect(NightNotice.reason(for: start, locale: british) == "30 minutes, it's after 22:00")
        settings.turnedOffAt = nil
        let (chapter, _) = await playing(minutes: 0)
        #expect(NightNotice.reason(for: try #require(chapter.nightStart), locale: british) == "This chapter, it's after 22:00")
    }

    // MARK: The car

    @Test func thePlayerKnowsOfTheCarWhicheverSaysSo() async throws {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: SmallServer(), downloadStore: store) { SilentEngine() }
        // The car can be there before the account is open.
        app.carSigns.insert(.screen)
        await app.start()
        let player = try #require(app.player)
        #expect(player.isInCar)
        app.carSigns.insert(.sound)
        app.carSigns.remove(.screen)
        #expect(player.isInCar)
        app.carSigns.remove(.sound)
        #expect(!player.isInCar)
    }
}
