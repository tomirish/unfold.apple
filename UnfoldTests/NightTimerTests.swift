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

    private func show(_ page: some View, isDark: Bool = false, size: UIContentSizeCategory = .large,
                      settling: Duration = .seconds(1.5)) async throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = isDark ? .dark : .light
        let host = UIHostingController(rootView: page.defaultAppStorage(defaults))
        host.traitOverrides.preferredContentSizeCategory = size
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: settling)
        return window
    }

    private func words(on window: UIWindow) throws -> String { try wordsSeen(on: window).replacing("\n", with: " ") }

    /// Reads the screen until it says all of `parts`, for five seconds at most. Answers with the last reading.
    private func words(on window: UIWindow, with parts: [String]) async throws -> String {
        let end = ContinuousClock.now + .seconds(5)
        while true {
            let seen = try words(on: window)
            if parts.allSatisfy({ seen.contains($0) }) || ContinuousClock.now > end { return seen }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private func subviews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + subviews(type, in: $0) }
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
            && before.contains("Bluetooth looks like a speaker"), "\(before)")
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
        try await Task.sleep(for: .seconds(8))
        #expect(try !words(on: window).contains("Turn Off") && player.nightStart != nil && player.sleep != .off)
    }

    /// A letter or two may be read wrong, so each word is looked for on its own.
    @Test(arguments: [UIContentSizeCategory.large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge])
    func theNoticeIsAllThereAtEverySize(size: UIContentSizeCategory) async throws {
        let (player, client) = await playing()
        let window = try await show(nowPlaying(player, client), size: size)
        defer { window.isHidden = true }
        let seen = try words(on: window)
        for word in ["Sleep timer on", "30 minutes", "after 10", "PM", "Turn Off"] { #expect(seen.contains(word), "\(word) in \(seen)") }
    }

    /// The colors in a window, a point to a pixel.
    private func colors(on window: UIWindow) throws -> [RGB] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let image = try #require(picture.cgImage)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return stride(from: 0, to: pixels.count, by: 4).map {
            RGB(red: Double(pixels[$0]) / 255, green: Double(pixels[$0 + 1]) / 255, blue: Double(pixels[$0 + 2]) / 255)
        }
    }

    private func count(_ one: RGB, in colors: [RGB]) -> Int {
        colors.count { abs($0.red - one.red) < 20 && abs($0.green - one.green) < 20 && abs($0.blue - one.blue) < 20 }
    }

    /// The player's buttons in light mode, opened over a page as in the app: only there the window's color
    /// came through. The few points of the light shade are the arrow of Close, on its light round button.
    @Test(arguments: [nil, Shades(dark: 0x7DE0A0, light: 0x7A1F6B)]) func inLightModeThePlayerHasTheAccentOfTheDark(picked: Shades?) async throws {
        let shades = try #require(picked ?? AppColor.unfold.shades)
        let (player, client) = await playing()
        let window = try await show(Color.clear.fullScreenCover(isPresented: .constant(true)) { nowPlaying(player, client) }.accent(picked))
        defer { window.isHidden = true }
        let colors = try colors(on: window)
        #expect(count(shades.dark, in: colors) > 1000 && count(shades.light, in: colors) < 100,
                "\(count(shades.dark, in: colors)) and \(count(shades.light, in: colors))")
    }

    /// The player is dark in light mode too, and the notice with it: on a dark ground, its button in the
    /// accent's shade for the dark.
    @Test(arguments: [nil, Shades(dark: 0x7DE0A0, light: 0x7A1F6B)]) func inLightModeTheNoticeIsDark(picked: Shades?) async throws {
        let shades = try #require(picked ?? AppColor.unfold.shades)
        for isInBar in [true, false] {
            let (player, _) = await playing()
            let notice = NightNotice(player: player, isInBar: isInBar).accent(picked)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).ignoresSafeArea()
            let window = try await show(notice)
            defer { window.isHidden = true }
            let colors = try colors(on: window)
            let bright = colors.count { min($0.red, $0.green, $0.blue) > 150 }
            #expect(count(shades.dark, in: colors) > 40 && count(shades.light, in: colors) == 0)
            // The letters are bright. The ground is ten times as large.
            #expect(bright > 100 && bright < 3000, "\(bright)")
        }
    }

    /// Play is pressed in the player: the timer starts under a notice that had nothing to say until then.
    @Test(arguments: [true, false]) func aPlayerThatWasOpenSaysSoToo(isDark: Bool) async throws {
        let (player, client) = await playing()
        player.setSleep(.off)
        settings.isNightOn = false
        settings.turnedOffAt = nil
        await player.pause()
        await player.resume()
        await player.pause()
        let window = try await show(nowPlaying(player, client), isDark: isDark)
        defer { window.isHidden = true }
        #expect(player.nightStart == nil && player.sleep == .off)
        settings.isNightOn = true
        await player.resume()
        let seen = try await words(on: window, with: ["30 minutes, it's after 10", "Turn Off"])
        #expect(seen.contains("30 minutes, it's after 10") && seen.contains("Turn Off"), "\(seen)")
    }

    @Test func turnOffHoldsForTheNight() async throws {
        let (player, client) = await playing(minutes: 0)
        let window = try await show(nowPlaying(player, client), settling: .zero)
        defer { window.isHidden = true }
        let before = try await words(on: window, with: ["This chapter, it's after 10", "Turn Off"])
        #expect(before.contains("This chapter, it's after 10") && before.contains("Turn Off"), "\(before)")
        // What the button does: SwiftUI offers its buttons only to a real screen reader.
        player.setSleep(.off)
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
