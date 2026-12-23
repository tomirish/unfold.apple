/// Says when the phone is shaken. The app's reads the accelerometer; tests use a fake.
@MainActor
public protocol ShakeSensor: AnyObject {
    var onShake: (() -> Void)? { get set }
    func start()
    func stop()
}

/// Tells a shake from everything else a phone goes through in a bed or a pocket: hard pushes, again
/// and again within a second. One knock is none, and turning over is never that hard.
public struct ShakeDetector: Sendable {
    /// In g, gravity included. A phone at rest feels 1.
    private static let hard = 2.0
    private var pushes: [Double] = []
    private var wasHard = false
    private var lastShake = -Double.infinity

    public init() {}

    /// Takes in how hard the phone is pushed, in g, gravity included, at a time in seconds. True once
    /// for each shake, and not again for three seconds.
    public mutating func feels(_ x: Double, _ y: Double, _ z: Double, at time: Double) -> Bool {
        let isHard = x * x + y * y + z * z >= Self.hard * Self.hard
        defer { wasHard = isHard }
        guard isHard, !wasHard, time - lastShake >= 3 else { return false }
        pushes = pushes.filter { time - $0 <= 1 } + [time]
        guard pushes.count >= 3 else { return false }
        pushes = []
        lastShake = time
        return true
    }
}

/// The last stretch of the sleep timer: the sound gets softer, and a shake asks for more time. The
/// timer alone decides both, so every way out of the last stretch also brings back the full sound.
@MainActor
final class SleepWatch {
    var onShake: (() -> Void)?

    private let engine: any AudioEngine
    private let shake: (any ShakeSensor)?
    private let settings: SleepSettings
    private var volume = 1.0
    private var isWatching = false
    /// How long this fade lasts: all of it, or what was left when the book went on in the middle of one.
    private var fade: Double?

    init(engine: any AudioEngine, shake: (any ShakeSensor)?, settings: SleepSettings) {
        self.engine = engine
        self.shake = shake
        self.settings = settings
        shake?.onShake = { [weak self] in
            if let self, isWatching { onShake?() }
        }
    }

    /// Told whenever anything changes that the timer, or playing, depends on.
    func follow(_ left: Double?, isPlaying: Bool) {
        let left = isPlaying ? left ?? .infinity : .infinity
        watch(left <= SleepRules.shakeTime && settings.isShakeOn)
        guard left <= SleepRules.fade else {
            fade = nil
            // Paused, nobody hears a jump.
            return turn(to: 1, over: isPlaying ? 0.5 : 0)
        }
        let length = max(fade ?? 0, left)
        fade = length
        // Where the sound is to be when the player's clock ticks next.
        turn(to: SleepRules.volume(left - 1, of: length), over: 1)
    }

    private func turn(to new: Double, over seconds: Double) {
        guard new != volume else { return }
        volume = new
        engine.setVolume(new, over: seconds)
    }

    private func watch(_ isOn: Bool) {
        guard isOn != isWatching else { return }
        isWatching = isOn
        if isOn { shake?.start() } else { shake?.stop() }
    }
}
