import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// The picked color in the app and on its widgets, and the page it is picked on.
@MainActor
@Suite(.serialized)
struct AppearanceAppTests {
    private let settings = AppearanceSettings(defaults: UserDefaults(suiteName: "unfold-appearance-\(UUID().uuidString)")!)

    private func model() async -> AppModel {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: SmallServer(), downloadStore: store, appearance: settings) { SilentEngine() }
        await app.start()
        return app
    }

    private func window(_ view: some View, height: CGFloat = 1500) async throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 440, height: height)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1))
        return window
    }

    /// The color at a point of the window, its middle if none is given.
    private func seen(_ window: UIWindow, at point: CGPoint? = nil) throws -> RGB {
        let point = point ?? CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in
            window.drawHierarchy(in: window.bounds.offsetBy(dx: -point.x, dy: -point.y), afterScreenUpdates: true)
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(try #require(picture.cgImage), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return RGB(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
    }

    private func isNear(_ one: RGB, _ other: RGB) -> Bool {
        abs(one.red - other.red) < 4 && abs(one.green - other.green) < 4 && abs(one.blue - other.blue) < 4
    }

    private func subviews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + subviews(type, in: $0) }
    }

    // MARK: The color

    @Test func theAssetsAreTheTablesOwn() throws {
        let accent = try #require(UIColor(named: "AccentColor")), onAccent = try #require(UIColor(named: "OnAccent"))
        let unfold = try #require(AppColor.unfold.shades)
        for (color, style, expected) in [(accent, UIUserInterfaceStyle.dark, unfold.dark), (accent, .light, unfold.light),
                                         (onAccent, .dark, Shades.onDark), (onAccent, .light, RGB(0xFFFFFF))] {
            var parts = (CGFloat(0), CGFloat(0), CGFloat(0))
            color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&parts.0, green: &parts.1, blue: &parts.2, alpha: nil)
            #expect(RGB(red: parts.0, green: parts.1, blue: parts.2) == expected)
        }
    }

    private struct Filled: View {
        let settings: AppearanceSettings
        let isInSheet: Bool

        var body: some View {
            Group {
                if isInSheet { Color.clear.sheet(isPresented: .constant(true)) { Rectangle().fill(.tint).ignoresSafeArea() } } else { Rectangle().fill(.tint).ignoresSafeArea() }
            }
            .accent(settings.picked)
        }
    }

    /// As the pages are filled, in each mode, changed while they are on screen.
    @Test(arguments: [false, true]) func thePickIsSeenAtOnce(isInSheet: Bool) async throws {
        let window = try await window(Filled(settings: settings, isInSheet: isInSheet), height: 800)
        defer { window.isHidden = true }
        let point = CGPoint(x: 220, y: 600)
        for style in [UIUserInterfaceStyle.dark, .light] {
            window.overrideUserInterfaceStyle = style
            for color in [AppColor.unfold, .green, .own, .unfold] {
                if color == .own { settings.pick(RGB(0x336699)) } else { settings.color = color }
                try await Task.sleep(for: .milliseconds(700))
                let expected = style == .dark ? settings.shades.dark : settings.shades.light, seen = try seen(window, at: point)
                #expect(isNear(seen, expected), "\(color), \(style.rawValue): \(seen.hex) for \(expected.hex)")
                // What UIKit draws: alerts, menus, the search field.
                var parts = (CGFloat(0), CGFloat(0), CGFloat(0))
                let tint = try #require(window.tintColor)
                tint.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&parts.0, green: &parts.1, blue: &parts.2, alpha: nil)
                #expect(isNear(RGB(red: parts.0, green: parts.1, blue: parts.2), expected), "\(color), \(style.rawValue)")
            }
        }
    }

    @Test(arguments: [UIUserInterfaceStyle.dark, .light]) func aFinishedCoversCheckIsOnThePick(style: UIUserInterfaceStyle) async throws {
        settings.color = .green
        let library = LibraryModel(api: PreviewData.client())
        await library.load()
        let book = try #require(library.books.first { library.progress[$0.id]?.isFinished == true })
        let window = try await window(CoverPlace(book: book, library: library).frame(width: 120).accent(settings.picked), height: 600)
        defer { window.isHidden = true }
        window.overrideUserInterfaceStyle = style
        try await Task.sleep(for: .milliseconds(700))
        // Above the check, inside the ring.
        let page = window.safeAreaLayoutGuide.layoutFrame, seen = try seen(window, at: CGPoint(x: page.midX + 43, y: page.midY - 7.5))
        let expected = try #require(style == .dark ? settings.shades.dark : settings.shades.light)
        #expect(isNear(seen, expected), "\(seen.hex) for \(expected.hex)")
    }

    @Test(arguments: [UIUserInterfaceStyle.dark, .light]) func aFinishedRowsCheckHasThePick(style: UIUserInterfaceStyle) async throws {
        settings.color = .green
        let library = LibraryModel(api: PreviewData.client())
        await library.load()
        let book = try #require(library.books.first { library.progress[$0.id]?.isFinished == true })
        let window = try await window(PlaceLine(book: book, library: library).frame(width: 200, alignment: .leading).accent(settings.picked), height: 600)
        defer { window.isHidden = true }
        window.overrideUserInterfaceStyle = style
        try await Task.sleep(for: .milliseconds(700))
        // Left of the check, inside its circle.
        let page = window.safeAreaLayoutGuide.layoutFrame, seen = try seen(window, at: CGPoint(x: page.midX - 96.5, y: page.midY + 2))
        let expected = try #require(style == .dark ? settings.shades.dark : settings.shades.light)
        #expect(isNear(seen, expected), "\(seen.hex) for \(expected.hex)")
    }

    @Test func signingOutLeavesIt() async {
        let app = await model()
        settings.pick(RGB(0x336699))
        await app.signOut()
        #expect(app.client == nil && app.appearance.color == .own && app.appearance.own == RGB(0x336699))
    }

    // MARK: The page

    @Test func thePageHasEveryColorAndIconAndPicks() async throws {
        let app = await model()
        let window = try await window(NavigationStack { AppearancePage(settings: settings, playback: app.playback) }.environment(app).accent(nil), height: 1700)
        defer { window.isHidden = true }
        try await expect(window, says: ["Light Mode", "#0E779D", "#FF6D10", "Play", "easy to read"] + AppColor.allCases.map(\.name), headers: ["App Icon"])
        let list = try #require(subviews(UICollectionView.self, in: window).first)
        #expect((0..<list.numberOfSections).map(list.numberOfItems) == [1, 8, 6, 1])
        list.delegate?.collectionView?(list, performPrimaryActionForItemAt: IndexPath(item: 3, section: 1))
        #expect(try await becomes { settings.color == .green })
        try await expect(window, says: ["#1A7A41"], not: ["#0E779D", "#FF6D10"])
    }

    /// Whatever mode the page itself is in, and with no color picked too.
    @Test(arguments: [AppColor.unfold, .green]) func eachCardIsInItsOwnShade(color: AppColor) async throws {
        settings.color = color
        let app = await model()
        let window = try await window(NavigationStack { AppearancePage(settings: settings, playback: app.playback) }.environment(app).accent(settings.picked))
        defer { window.isHidden = true }
        for style in [UIUserInterfaceStyle.dark, .light] {
            window.overrideUserInterfaceStyle = style
            try await Task.sleep(for: .milliseconds(700))
            let list = try #require(subviews(UICollectionView.self, in: window).first)
            let cell = try #require(list.cellForItem(at: IndexPath(item: 0, section: 0)))
            let cards = cell.convert(cell.bounds, to: window)
            for (place, expected) in [(0.25, settings.shades.light), (0.75, settings.shades.dark)] {
                // On the button, beside its word, wherever it is in the height of the card.
                let column = try stride(from: cards.minY, to: cards.maxY, by: 4).map { try seen(window, at: CGPoint(x: cards.minX + cards.width * place - 45, y: $0)) }
                #expect(column.contains { isNear($0, expected) }, "\(expected.hex) in \(style.rawValue): \(Set(column.map(\.hex)))")
            }
        }
    }

    @Test func theSystemKnowsEveryIcon() throws {
        let icons = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let others = try #require(icons["CFBundleAlternateIcons"] as? [String: Any])
        #expect(Set(others.keys) == Set(AppColor.icons.compactMap(\.iconName)))
        for color in AppColor.icons where color != .unfold { #expect(UIImage(named: "Logo-\(color.name)") != nil) }
    }

    // MARK: The widgets

    @Test func theWidgetsAreToldOfThePick() async throws {
        let folder = WidgetFolder(root: FileManager.default.temporaryDirectory.appending(path: "Widget \(UUID().uuidString)"))
        final class Reloads { var count = 0 }
        let reloads = Reloads(), app = await model()
        let bridge = WidgetBridge(app: app, folder: folder, reload: { reloads.count += 1 })
        func becomes(_ shades: Shades?) async -> Bool {
            for _ in 0..<200 where folder.color() != shades { try? await Task.sleep(for: .milliseconds(20)) }
            return folder.color() == shades
        }
        bridge.follow()
        try await Task.sleep(for: .milliseconds(300))
        #expect(folder.color() == nil)
        settings.color = .blue
        #expect(await becomes(AppColor.blue.shades))
        // A finger on the color picker: the last one counts, and the widgets aren't drawn for each.
        let before = reloads.count
        for step in 0..<100 {
            settings.pick(RGB(UInt32(0x300000 + step)))
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await becomes(Shades(of: RGB(0x300063))))
        #expect(reloads.count - before <= 4)
        await app.signOut()
        #expect(folder.color() == Shades(of: RGB(0x300063)))
        #expect(BookProvider(folder: folder).timeline(from: .now).entries.allSatisfy { $0.color == folder.color() })
        settings.color = .unfold
        #expect(await becomes(nil))
    }

    @Test func theWidgetsButtonHasThePickedColor() async throws {
        let book = WidgetBook(id: "b1", title: "", author: "", place: 0, duration: 60, speed: 1, isPlaying: false, written: .now)
        for (picked, expected) in [(nil, RGB(0xFFFFFF)), (AppColor.blue.shades?.dark, RGB(0x77CCEA))] {
            let button = PlayButton(book: book, tint: .black, round: 200).environment(\.buttonColor, picked?.color)
            let window = try await window(button, height: 600)
            defer { window.isHidden = true }
            // Above the symbol, inside the circle.
            let page = window.safeAreaLayoutGuide.layoutFrame, seen = try seen(window, at: CGPoint(x: page.midX, y: page.midY - 80))
            #expect(isNear(seen, expected), "\(seen.hex)")
        }
    }
}
