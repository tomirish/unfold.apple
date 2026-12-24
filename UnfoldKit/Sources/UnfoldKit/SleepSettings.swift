import Foundation

/// The listener's choices about sleep, and where the timer last stopped a book. Kept on this phone.
public struct SleepSettings: @unchecked Sendable {
    /// How far to go back after sleep, in seconds. 0 is off.
    public static let rewinds = [0, 10, 15, 30, 60, 120, 300]
    public static let rewindKey = "rewindAfterSleep", shakeKey = "shakeAddsSleepTime", ownMinutesKey = "ownSleepMinutes"
    /// How long the timer that starts by itself may be, in minutes. 0 is the end of the chapter.
    public static let nightLengths = SleepRules.minutes + [0]
    public static let nightKey = "sleepAtNight", nightFromKey = "sleepNightFrom", nightUntilKey = "sleepNightUntil",
                      nightMinutesKey = "sleepNightMinutes"
    private static let sleptKey = "sleptAt", turnedOffKey = "sleepTurnedOffAt"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// How far to go back after sleep.
    public var rewind: Int {
        get { defaults.object(forKey: Self.rewindKey) as? Int ?? 30 }
        nonmutating set { defaults.set(min(max(0, newValue), Self.rewinds.last ?? 0), forKey: Self.rewindKey) }
    }
    /// Whether a shake near the end adds five minutes.
    public var isShakeOn: Bool {
        get { defaults.object(forKey: Self.shakeKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.shakeKey) }
    }
    /// The length of their own the listener chose last.
    public var ownMinutes: Int {
        get { defaults.object(forKey: Self.ownMinutesKey) as? Int ?? 20 }
        nonmutating set {
            let range = SleepRules.ownMinutes
            defaults.set(min(max(newValue, range.lowerBound), range.upperBound), forKey: Self.ownMinutesKey)
        }
    }
    /// Whether the timer starts by itself at night.
    public var isNightOn: Bool {
        get { defaults.bool(forKey: Self.nightKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.nightKey) }
    }
    /// 10 PM to 6 AM at first.
    public var night: NightHours {
        get {
            NightHours(from: defaults.object(forKey: Self.nightFromKey) as? Int ?? 1320,
                       until: defaults.object(forKey: Self.nightUntilKey) as? Int ?? 360)
        }
        nonmutating set {
            defaults.set(newValue.from, forKey: Self.nightFromKey)
            defaults.set(newValue.until, forKey: Self.nightUntilKey)
        }
    }
    /// One of `nightLengths`.
    public var nightMinutes: Int {
        get { defaults.object(forKey: Self.nightMinutesKey) as? Int ?? 30 }
        nonmutating set { defaults.set(newValue, forKey: Self.nightMinutesKey) }
    }
    /// When the listener last turned a timer off by hand: it does not start by itself again that night.
    var turnedOffAt: Date? {
        get { defaults.object(forKey: Self.turnedOffKey) as? Date }
        nonmutating set { defaults.set(newValue, forKey: Self.turnedOffKey) }
    }

    func fellAsleep(in book: String, at place: Double) {
        defaults.set(["book": book, "place": place], forKey: Self.sleptKey)
    }

    /// How far to go back now that this book plays again from `place`. Asked once for each sleep: a
    /// place other than the one it stopped at was chosen, or is another device's, and is left alone.
    func takeRewind(of book: String, from place: Double) -> Double {
        guard let slept = defaults.dictionary(forKey: Self.sleptKey), slept["book"] as? String == book,
              let stopped = slept["place"] as? Double else { return 0 }
        forgetSleep()
        return abs(stopped - place) <= 1 ? Double(rewind) : 0
    }

    /// For signing out.
    public func forgetSleep() { defaults.removeObject(forKey: Self.sleptKey) }
}
