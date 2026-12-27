import Foundation
import Observation

/// How playing works, chosen in Settings and kept on this device.
@MainActor
@Observable
public final class PlaybackSettings {
    /// The lengths the system has a symbol for, in seconds.
    nonisolated public static let skips = [5, 10, 15, 30, 45, 60]

    public var skipBack: Int { didSet { defaults.set(skipBack, forKey: Self.skipBackKey) } }
    public var skipForward: Int { didSet { defaults.set(skipForward, forKey: Self.skipForwardKey) } }
    /// The speed a book never started opens with.
    public var newBookSpeed: Double { didSet { defaults.set(newBookSpeed, forKey: Self.speedKey) } }
    /// Go back a little when the listener comes back to a book.
    public var rewinds: Bool { didSet { defaults.set(rewinds, forKey: Self.rewindsKey) } }
    /// The progress bar only shows, here, on the Lock Screen and in the car.
    public var isBarLocked: Bool { didSet { defaults.set(isBarLocked, forKey: Self.lockKey) } }
    /// The words under the symbols of the player's strip of buttons.
    public var hasButtonWords: Bool { didSet { defaults.set(hasButtonWords, forKey: Self.wordsKey) } }

    private let defaults: UserDefaults
    private static let skipBackKey = "skipBack", skipForwardKey = "skipForward", speedKey = "newBookSpeed"
    private static let rewindsKey = "rewinds", lockKey = "isBarLocked", wordsKey = "hasButtonWords"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func kept<T: Equatable>(_ key: String, among choices: [T], or first: T) -> T {
            (defaults.object(forKey: key) as? T).flatMap { choices.contains($0) ? $0 : nil } ?? first
        }
        skipBack = kept(Self.skipBackKey, among: Self.skips, or: 15)
        skipForward = kept(Self.skipForwardKey, among: Self.skips, or: 30)
        newBookSpeed = kept(Self.speedKey, among: BookSpeeds.choices, or: 1)
        rewinds = kept(Self.rewindsKey, among: [true, false], or: true)
        isBarLocked = kept(Self.lockKey, among: [true, false], or: false)
        hasButtonWords = kept(Self.wordsKey, among: [true, false], or: true)
    }

    /// How far to go back after so many seconds away: enough to find the thread, and nothing after a
    /// short stop.
    nonisolated static func rewind(after away: TimeInterval) -> Double {
        switch away {
        case ..<10: 0
        case ...300: 5
        case ...3600: 10
        case ...86_400: 20
        default: 30
        }
    }
}
