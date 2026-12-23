/// The system runs audio intents in the app, so these are never called; the app has the real ones.
enum WidgetActions {
    static func play(_ bookID: String) async {}
    static func pause() async {}
}
