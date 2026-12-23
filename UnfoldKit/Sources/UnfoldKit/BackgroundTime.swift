/// Time from the system to go on in the background. With sound Unfold runs on by itself; without any,
/// as between two books, a locked phone would stop it within seconds.
@MainActor
public protocol BackgroundTime: AnyObject {
    /// Asks for time, a second ask replacing the first. `ranOut` is called when it is used up, just
    /// before Unfold is stopped.
    func begin(_ ranOut: @escaping @MainActor () -> Void)
    func end()
}
