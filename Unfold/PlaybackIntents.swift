import AppIntents

/// The widgets' buttons. The widgets name them, and as audio intents the system runs them in the
/// app, launched for it with no window if need be. `WidgetActions` is each target's own.
struct PlayBookIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Book"
    static let isDiscoverable = false

    @Parameter(title: "Book") var bookID: String

    init() {}

    init(bookID: String) {
        self.bookID = bookID
    }

    func perform() async throws -> some IntentResult {
        await WidgetActions.play(bookID)
        return .result()
    }
}

struct PauseBookIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Pause Book"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await WidgetActions.pause()
        return .result()
    }
}
