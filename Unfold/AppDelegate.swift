import UIKit

/// Only here for downloads: the system wakes Unfold when a background download finishes, and the
/// handler it gives must be called once the session has delivered every event. The account is
/// opened too, with no window: a file whose token ran out needs a new one.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundDownloader.identifier else {
            completionHandler()
            return
        }
        BackgroundDownloader.finishEvents = completionHandler
        Task { await AppModel.shared.start() }
    }
}
