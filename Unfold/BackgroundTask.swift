import UnfoldKit
#if canImport(UIKit)
import UIKit

/// Time from iOS and tvOS to change books on a locked device: about half a minute.
@MainActor
final class BackgroundTask: BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    func begin(_ ranOut: @escaping @MainActor () -> Void) {
        let old = task
        // The system calls this on the main thread, and ends Unfold altogether if the task is not ended
        // before it returns.
        task = UIApplication.shared.beginBackgroundTask(withName: "Next book") {
            MainActor.assumeIsolated { ranOut() }
        }
        if old != .invalid { UIApplication.shared.endBackgroundTask(old) }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
#else

/// The Mac lets Unfold run on.
@MainActor
final class BackgroundTask: BackgroundTime {
    func begin(_ ranOut: @escaping @MainActor () -> Void) {}
    func end() {}
}
#endif
