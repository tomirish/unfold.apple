import Foundation
import Observation
import SwiftUI

/// A color as three whole numbers, the way a hex color is written.
public struct RGB: Codable, Equatable, Hashable, Sendable {
    /// Red, green and blue, as in 0xFF6D10.
    let value: UInt32

    init(_ value: UInt32) { self.value = value & 0xFFFFFF }

    /// From parts between 0 and 1. A color beyond them becomes the nearest there is.
    public init(red: Double, green: Double, blue: Double) {
        func whole(_ part: Double) -> UInt32 { part.isNaN ? 0 : UInt32((min(max(part, 0), 1) * 255).rounded()) }
        self.init(whole(red) << 16 | whole(green) << 8 | whole(blue))
    }

    public var red: Int { Int(value >> 16 & 0xFF) }
    public var green: Int { Int(value >> 8 & 0xFF) }
    public var blue: Int { Int(value & 0xFF) }
    public var color: Color { Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }
    public var hex: String { String(format: "#%06X", value) }

    /// How bright it looks, 0 to 1, as WCAG counts it.
    private var luminance: Double {
        func linear(_ part: Int) -> Double {
            let part = Double(part) / 255
            return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG's contrast, 1 to 21. Text needs 4.5.
    func contrast(with other: RGB) -> Double {
        (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05)
    }

    fileprivate func reads(on backgrounds: [RGB]) -> Bool { backgrounds.allSatisfy { contrast(with: $0) >= 4.5 } }

    /// The same hue brighter, 0 as it is to 1 for white: first up to its brightest, then paler.
    fileprivate func lighter(by amount: Double) -> RGB {
        let parts = [red, green, blue].map { Double($0) / 255 }, high = parts.max() ?? 0
        let isGray = red == green && green == blue
        let bright = isGray ? parts : parts.map { $0 + ($0 / high - $0) * min(1, amount * 2) }
        let paler = isGray ? amount : max(0, amount * 2 - 1)
        let mixed = bright.map { $0 + (1 - $0) * paler }
        return RGB(red: mixed[0], green: mixed[1], blue: mixed[2])
    }

    /// The same hue darker, 0 as it is to 1 for black.
    fileprivate func darker(by amount: Double) -> RGB {
        RGB(red: Double(red) / 255 * (1 - amount), green: Double(green) / 255 * (1 - amount), blue: Double(blue) / 255 * (1 - amount))
    }
}

/// The two colors the app needs from one: for dark mode and for light mode.
public struct Shades: Codable, Equatable, Hashable, Sendable {
    public let dark: RGB
    public let light: RGB

    /// What stands behind them: the page and the cards of each mode.
    static let darkBackgrounds = [RGB(0x000000), RGB(0x1C1C1E)]
    static let lightBackgrounds = [RGB(0xFFFFFF), RGB(0xF2F2F7)]
    /// The words on a button filled with the dark shade. On the light one they are white.
    public static let onDark = RGB(0x121213)

    init(dark: UInt32, light: UInt32) {
        self.dark = RGB(dark)
        self.light = RGB(light)
    }

    /// From any color: as it is where it can be read, and else changed just as far as that takes.
    public init(of picked: RGB) {
        dark = Self.least(on: Self.darkBackgrounds, picked.lighter)
        light = Self.least(on: Self.lightBackgrounds, picked.darker)
    }

    private static func least(on backgrounds: [RGB], _ changed: (Double) -> RGB) -> RGB {
        if changed(0).reads(on: backgrounds) { return changed(0) }
        var low = 0.0, high = 1.0
        for _ in 0..<12 {
            let middle = (low + high) / 2
            if changed(middle).reads(on: backgrounds) { high = middle } else { low = middle }
        }
        return changed(high)
    }
}

/// The colors to pick from for buttons, bars and rows.
public enum AppColor: String, CaseIterable, Sendable {
    case unfold, orange, blue, green, yellow, pink, purple, own

    /// The one table of them. After a change here run `scripts/make_icons.py`; Unfold's own are in
    /// the asset catalog too, as the accent. Nil for the listener's own.
    public var shades: Shades? {
        switch self {
        case .unfold: Shades(dark: 0xFF6D10, light: 0x0E779D)
        case .orange: Shades(dark: 0xFF6D10, light: 0xB5431A)
        case .blue: Shades(dark: 0x77CCEA, light: 0x0E779D)
        case .green: Shades(dark: 0x7DDB9C, light: 0x1A7A41)
        case .yellow: Shades(dark: 0xFFD166, light: 0x845C00)
        case .pink: Shades(dark: 0xFF94BD, light: 0xB32D68)
        case .purple: Shades(dark: 0xC3A8FF, light: 0x6A45BD)
        case .own: nil
        }
    }

    public var name: String {
        switch self {
        case .unfold: "Original"
        case .own: "Your Own"
        default: rawValue.capitalized
        }
    }

    /// The colors the icon comes in. Unfold's is the orange one.
    public static let icons = allCases.filter { $0 != .orange && $0 != .own }

    /// The icon's name for the system. Nil is the icon the app comes with.
    public var iconName: String? { self == .unfold ? nil : "AppIcon-\(name)" }
}

/// How Unfold looks, chosen in Settings and kept on this device, whoever is signed in.
@MainActor
@Observable
public final class AppearanceSettings {
    public var color: AppColor { didSet { defaults.set(color.rawValue, forKey: Self.colorKey) } }
    /// The listener's own color as they picked it, kept while another is in use.
    public private(set) var own: RGB { didSet { defaults.set(Int(own.value), forKey: Self.ownKey) } }

    private let defaults: UserDefaults
    private static let colorKey = "appColor", ownKey = "ownColor"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        color = defaults.string(forKey: Self.colorKey).flatMap(AppColor.init) ?? .unfold
        own = (defaults.object(forKey: Self.ownKey) as? Int).flatMap(UInt32.init(exactly:)).map(RGB.init) ?? RGB(0xFF6D10)
    }

    /// Any color at all, for Your Own.
    public func pick(_ color: RGB) {
        own = color
        self.color = .own
    }

    public var shades: Shades { color.shades ?? Shades(of: own) }

    /// Nil while the listener has picked nothing: Unfold looks as it always did.
    public var picked: Shades? { color == .unfold ? nil : shades }
}
