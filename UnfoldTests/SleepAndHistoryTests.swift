import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// A book with chapters, for the sheets.
private struct ChapterServer: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        guard request.url?.path().hasSuffix("/play") == true else { return HTTPResponse(status: 200, body: Data("{}".utf8)) }
        let chapters = (0..<20).map { #"{"id":\#($0),"start":\#($0 * 1800),"end":\#(($0 + 1) * 1800),"title":"Part \#($0 + 1)"}"# }
        return HTTPResponse(status: 200, body: Data(#"{"id":"s1","libraryItemId":"b1","displayTitle":"Three Parts","currentTime":5000,"duration":36000,"audioTracks":[{"index":1,"duration":36000}],"chapters":[\#(chapters.joined(separator: ","))]}"#.utf8))
    }
}

@MainActor
@Suite(.serialized)
struct SleepAndHistoryTests {
    private func playing() async -> (Player, PlaybackHistory) {
        let net = ChapterServer()
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let client = ABSClient(server: person().server, keeper: TokenKeeper(store: InMemorySecretStore(person()), transport: net), transport: net)
        let player = Player(api: OfflinePlayback(remote: client, local: client, store: store), engine: SilentEngine(),
                            device: DeviceInfo(deviceId: "test", clientVersion: "0", model: "iPhone"))
        let history = PlaybackHistory(store: store)
        player.history = history
        await player.play("b1")
        return (player, history)
    }

    /// Shows a page as a phone would, and answers with its picture (kept in the simulator's temporary folder).
    private func picture(_ name: String, _ page: some View, dark: Bool = false, size: UIContentSizeCategory = .large) async throws -> UIImage {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        // The player keeps its open list, and not for the tests after this one.
        let host = UIHostingController(rootView: page.defaultAppStorage(UserDefaults(suiteName: "unfold-pictures-\(UUID().uuidString)")!))
        host.traitOverrides.preferredContentSizeCategory = size
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold pictures")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try image.pngData()?.write(to: folder.appending(path: "\(name).png"))
        return image
    }

    @Test func theSleepSheetInAllItsStates() async throws {
        let (player, _) = await playing()
        #expect(player.chapterEnds().map(\.count) == [1, 2, 3])
        _ = try await picture("sleep-off", NavigationStack { SleepPanel(player: player) {}.navigationTitle("Sleep Timer").navigationBarTitleDisplayMode(.inline) })
        player.sleep(inMinutes: 15)
        _ = try await picture("sleep-running-dark", NavigationStack { SleepPanel(player: player) {}.navigationTitle("Sleep Timer").navigationBarTitleDisplayMode(.inline) }, dark: true)
        _ = try await picture("sleep-largest-text", NavigationStack { SleepPanel(player: player) {}.navigationTitle("Sleep Timer").navigationBarTitleDisplayMode(.inline) }, size: .accessibilityExtraExtraExtraLarge)
        _ = try await picture("sleep-settings", Form { SleepSettingsRows() })
    }

    @Test func theHistoryInAllItsStates() async throws {
        let (player, history) = await playing()
        _ = try await picture("history-empty", HistoryPanel(player: player, history: history))
        player.seek(to: 27840)
        player.skip(by: 30)
        history.note(.slept, in: "b1", from: 21530, to: 21530)
        history.note(.rewind, in: "b1", from: 21530, to: 21500)
        history.note(.otherDevice, in: "b1", from: 21500, to: 30000)
        history.note(.finished, in: "b1", from: 30000, to: 30000)
        _ = try await picture("history", HistoryPanel(player: player, history: history), dark: true)
        _ = try await picture("history-largest-text", HistoryPanel(player: player, history: history), size: .accessibilityExtraExtraExtraLarge)
        #expect(history.lines.map(HistoryPanel.text)[4...] == ["Skipped from 7:44:00 to 7:44:30", "Jumped from 1:23:20 to 7:44:00"])
    }

    /// The whole way through the app: More's Mark as Finished, the notice with Undo, and the list.
    @Test func markedInThePlayerAndUndoneOverTheTabs() async throws {
        let server = SmallServer()
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: store) { SilentEngine() }
        await app.start()
        let player = try #require(app.player), library = try #require(app.library), client = try #require(app.client)
        await library.load()
        #expect(app.upNext != nil && app.ahead != nil && app.browse != nil && player.background != nil)
        await player.play("b1")
        _ = try await picture("player", NowPlayingView(player: player, client: client).environment(app))
        _ = try await picture("player-sleep", NowPlayingView(player: player, client: client, panel: .sleep).environment(app), dark: true)
        _ = try await picture("player-history", NowPlayingView(player: player, client: client, panel: .history).environment(app))
        await app.finish?.markFinished()
        #expect(player.session == nil && library.progress["b1"]?.isFinished == true && library.continueListening.isEmpty)
        let link = Binding<String?>(get: { nil }, set: { _ in })
        _ = try await picture("notice", MainView(library: library, player: player, client: client, tappedBook: link).environment(app), dark: true)
        await app.finish?.undo()
        #expect(app.finish?.marked == nil && library.continueListening.map(\.id) == ["b1"])
        await app.signOut()
        #expect(app.upNext == nil && app.ahead == nil && app.browse == nil)
    }

    @Test func theRewindsHaveNames() {
        #expect(SleepSettings.rewinds.map(SleepSettingsRows.label) == ["Off", "10 Seconds", "15 Seconds", "30 Seconds", "1 Minute", "2 Minutes", "5 Minutes"])
    }
}
