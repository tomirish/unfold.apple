import CoreMotion
import UnfoldKit

/// Reads the accelerometer while it is on, also with the phone locked: a book is playing then, so
/// Unfold runs. iOS's own shake event comes only to a window on screen.
@MainActor
final class MotionShakeSensor: ShakeSensor {
    var onShake: (() -> Void)?
    private let motion = CMMotionManager()
    private var detector = ShakeDetector()

    init() {
        motion.accelerometerUpdateInterval = 1 / 25
    }

    func start() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        detector = ShakeDetector()
        motion.startAccelerometerUpdates(to: .main) { [weak self] reading, _ in
            guard let reading else { return }
            let push = reading.acceleration, time = reading.timestamp
            MainActor.assumeIsolated {
                guard let self, self.detector.feels(push.x, push.y, push.z, at: time) else { return }
                self.onShake?()
            }
        }
    }

    func stop() { motion.stopAccelerometerUpdates() }
}
