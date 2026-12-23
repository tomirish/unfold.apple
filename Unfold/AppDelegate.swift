import UIKit

/// Starts the widgets' side of the app with every launch, a widget's button's too, which opens no
/// window. The rest is for downloads: the system wakes Unfold when a background download finishes, and the
/// handler it gives must be called once the session has delivered every event. The account is
/// opened too, with no window: a file whose token ran out needs a new one.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        WidgetBridge.shared?.follow()
        return true
    }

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
