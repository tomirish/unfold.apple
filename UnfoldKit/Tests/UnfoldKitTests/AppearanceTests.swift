import Foundation
import ImageIO
import Testing
@testable import UnfoldKit

/// The hue as a place on the circle, 0 to 6, and how far apart the parts are. Gray has no hue.
private func hue(_ color: RGB) -> (place: Double, spread: Double) {
    let parts = [color.red, color.green, color.blue].map(Double.init)
    let high = parts.max()!, spread = high - parts.min()!
    guard spread > 0 else { return (0, 0) }
    let place = switch high {
    case parts[0]: (parts[1] - parts[2]) / spread
    case parts[1]: 2 + (parts[2] - parts[0]) / spread
    default: 4 + (parts[0] - parts[1]) / spread
    }
    return (place < 0 ? place + 6 : place, spread)
}

private func reads(_ color: RGB, on backgrounds: [RGB]) -> Bool { backgrounds.allSatisfy { color.contrast(with: $0) >= 4.5 } }

struct AppColorTests {
    /// Every color there is, in steps, with black, white and the grays.
    private static let all: [RGB] = {
        let steps = stride(from: 0, through: 255, by: 15).map { UInt32($0) }
        return steps.flatMap { red in steps.flatMap { green in steps.map { RGB(red << 16 | green << 8 | $0) } } }
    }()

    @Test func contrastIsCountedAsTheStandardDoes() {
        #expect(abs(RGB(0x000000).contrast(with: RGB(0xFFFFFF)) - 21) < 0.001)
        #expect(RGB(0x777777).contrast(with: RGB(0x777777)) == 1)
        #expect(abs(RGB(0x777777).contrast(with: RGB(0xFFFFFF)) - 4.478) < 0.001)
        #expect(RGB(0x123456).contrast(with: RGB(0xFFFFFF)) == RGB(0xFFFFFF).contrast(with: RGB(0x123456)))
    }

    @Test func thereAreSevenAndTheListenersOwn() {
        #expect(AppColor.allCases.map(\.name) == ["Unfold", "Orange", "Blue", "Green", "Yellow", "Pink", "Purple", "Your Own"])
        #expect(AppColor.allCases.filter { $0.shades == nil } == [.own])
    }

    @Test(arguments: AppColor.allCases.compactMap(\.shades)) func eachCanBeReadAsTextAndUnderIt(shades: Shades) {
        #expect(reads(shades.dark, on: Shades.darkBackgrounds + [Shades.onDark]))
        #expect(reads(shades.light, on: Shades.lightBackgrounds))
    }

    @Test func anyColorCanBeReadAndKeepsItsHue() {
        for picked in Self.all {
            let shades = Shades(of: picked), before = hue(picked)
            #expect(reads(shades.dark, on: Shades.darkBackgrounds + [Shades.onDark]), "\(picked.hex)")
            #expect(reads(shades.light, on: Shades.lightBackgrounds), "\(picked.hex)")
            for shade in [shades.dark, shades.light] {
                let after = hue(shade)
                if before.spread == 0 {
                    #expect(after.spread == 0, "\(picked.hex) became \(shade.hex)")
                } else if after.spread > 0 {
                    // Parts are whole numbers, so a pale color's hue can only be met so closely.
                    let apart = abs(after.place - before.place)
                    #expect(min(apart, 6 - apart) <= 2 / after.spread, "\(picked.hex) became \(shade.hex)")
                }
            }
        }
    }

    @Test func aColorIsChangedOnlyAsFarAsItMustBe() {
        for picked in Self.all {
            let shades = Shades(of: picked)
            for (shade, backgrounds) in [(shades.dark, Shades.darkBackgrounds), (shades.light, Shades.lightBackgrounds)] {
                if reads(picked, on: backgrounds) {
                    #expect(shade == picked)
                } else {
                    #expect(backgrounds.map(shade.contrast).min()! < 4.6, "\(picked.hex) became \(shade.hex)")
                }
            }
        }
    }

    @Test func aDeepColorTurnsBrightNotGray() {
        let shade = Shades(of: RGB(0x000080)).dark
        #expect(shade.blue == 255 && shade.red == shade.green && shade.red < 150)
    }

    @Test func theHexIsWrittenAsPeopleTypeIt() {
        #expect(RGB(0x00AB0F).hex == "#00AB0F")
    }

    /// The color picker can give more than a screen's usual colors.
    @Test func aColorBeyondTheUsualOnesIsTheNearest() {
        #expect(RGB(red: 1.2, green: -0.1, blue: 0.5) == RGB(0xFF0080))
        #expect(RGB(red: .nan, green: .infinity, blue: 0) == RGB(0x00FF00))
    }

    @Test func thereAreSixIcons() {
        #expect(AppColor.icons == [.unfold, .blue, .green, .yellow, .pink, .purple])
        #expect(AppColor.icons.map(\.iconName) == [nil, "AppIcon-Blue", "AppIcon-Green", "AppIcon-Yellow", "AppIcon-Pink", "AppIcon-Purple"])
    }
}

@MainActor
struct AppearanceSettingsTests {
    private let defaults = UserDefaults(suiteName: "unfold-appearance-\(UUID().uuidString)")!

    @Test func beginsAsUnfold() {
        let settings = AppearanceSettings(defaults: defaults)
        #expect(settings.color == .unfold && settings.picked == nil)
        #expect(settings.shades == AppColor.unfold.shades)
    }

    @Test(arguments: AppColor.allCases) func isKept(color: AppColor) {
        AppearanceSettings(defaults: defaults).color = color
        #expect(AppearanceSettings(defaults: defaults).color == color)
    }

    @Test func theListenersOwnIsKeptAlsoWhileAnotherIsPicked() {
        let first = AppearanceSettings(defaults: defaults)
        first.pick(RGB(0x336699))
        #expect(first.color == .own && first.picked == Shades(of: RGB(0x336699)))
        first.color = .green
        #expect(first.picked == AppColor.green.shades)
        let again = AppearanceSettings(defaults: defaults)
        #expect(again.color == .green && again.own == RGB(0x336699))
        again.color = .own
        #expect(again.shades == Shades(of: RGB(0x336699)))
    }

    @Test func whatIsNoChoiceIsLeftAlone() {
        defaults.set("plaid", forKey: "appColor")
        defaults.set(-4, forKey: "ownColor")
        let settings = AppearanceSettings(defaults: defaults)
        #expect(settings.color == .unfold && settings.own == AppColor.unfold.shades?.dark)
    }
}

struct WidgetColorTests {
    private let folder = WidgetFolder(root: FileManager.default.temporaryDirectory.appending(path: "widget \(UUID().uuidString)"))
    private let blue = AppColor.blue.shades!

    @Test func isWrittenAndReadBack() throws {
        #expect(folder.color() == nil)
        try folder.writeColor(blue)
        #expect(folder.color() == blue)
        try folder.writeColor(nil)
        #expect(folder.color() == nil)
        try folder.writeColor(nil)
    }

    /// It is this device's, not the account's.
    @Test func staysWithAnotherBookAndAfterSigningOut() throws {
        try folder.writeColor(blue)
        try folder.write(.nothingStarted)
        try folder.write(.signedOut)
        #expect(folder.color() == blue && folder.read() == .signedOut)
    }

    @Test func aDamagedFileIsNoColor() throws {
        try folder.writeColor(blue)
        try Data("plaid".utf8).write(to: folder.colorFile)
        #expect(folder.color() == nil)
    }
}

/// What the table is for: nothing in the app names a color of its own, and the icons are drawn from it.
struct ColorSourceTests {
    private let root = URL(filePath: #filePath).appending(path: "../../../..").standardizedFileURL

    @Test func theAccentIsWrittenOutInOnePlaceOnly() throws {
        var places: Set<String> = []
        for folder in ["Unfold", "Mac", "TV", "UnfoldWidgets"] {
            let files = try #require(FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                // `Color.accentColor` never follows the pick.
                if text.contains(/\.accentColor|"AccentColor"/) { places.insert(file.lastPathComponent) }
            }
        }
        #expect(places == ["Accent.swift"])
    }

    /// Run `scripts/make_icons.py` when this fails.
    @Test(arguments: AppColor.icons.filter { $0 != .unfold }) func theIconHasTheColorOfTheTable(color: AppColor) throws {
        let name = try #require(color.iconName), dark = try #require(color.shades?.dark)
        for file in ["AppIcon.png", "AppIcon-dark.png"] {
            let url = root.appending(path: "Unfold/Icons.xcassets/\(name).appiconset/\(file)")
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil)), icon = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(icon.width == 1024 && icon.height == 1024)
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // Halfway down the tall bar left of the fold, halfway between a fifth lighter and 18% darker.
            context.draw(icon, in: CGRect(x: -452, y: -512, width: 1024, height: 1024))
            for (seen, part) in zip(pixel, [dark.red, dark.green, dark.blue]) {
                let expected = (Double(part) + (255 - Double(part)) * 0.2 + Double(part) * 0.82) / 2
                #expect(abs(Double(seen) - expected) < 4, "\(file): \(pixel)")
            }
        }
    }
}
