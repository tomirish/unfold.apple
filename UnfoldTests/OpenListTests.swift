import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// A book with its author, for the whole header.
private struct BookServer: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        guard request.url?.path().hasSuffix("/play") == true else { return try await SmallServer().send(request) }
        return HTTPResponse(status: 200, body: Data(#"{"id":"s1","libraryItemId":"b1","displayTitle":"Three Parts","displayAuthor":"Ben Example","currentTime":5000,"duration":36000,"audioTracks":[{"index":1,"duration":36000}],"chapters":[{"id":0,"start":0,"end":36000,"title":"One"}]}"#.utf8))
    }
}

/// The player's lists: in the cover's place on a large window that stands up, a sheet elsewhere.
@MainActor
@Suite(.serialized)
struct OpenListTests {
    @Test func whichTakeTheCoversPlace() {
        func fits(_ width: CGFloat, _ height: CGFloat, _ size: DynamicTypeSize = .large) -> [PlayerPanel] {
            PlayerPanel.allCases.filter { $0.fitsCoversPlace(in: CGSize(width: width, height: height), textSize: size) }
        }
        let lists: [PlayerPanel] = [.chapters, .bookmarks, .history, .sleep, .upNext]
        // An open Duo that stands up, and an iPad.
        #expect(fits(669, 835) == lists && fits(1032, 1270) == lists && fits(669, 835, .xxxLarge) == lists)
        // On its side, a low window, and the largest text.
        #expect(fits(951, 590) == [] && fits(700, 720) == [] && fits(669, 835, .accessibility1) == [])
    }

    private func playing() async throws -> (AppModel, Player, ABSClient) {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: BookServer(), downloadStore: store) { SilentEngine() }
        await app.start()
        let player = try #require(app.player)
        await player.play("b1")
        return (app, player, try #require(app.client))
    }

    private struct Controls: View {
        let player: Player
        let client: ABSClient
        let hasSmallCover: Bool
        @Namespace private var fold

        var body: some View {
            PlayerControls(player: player, client: client, bookmarks: nil, panel: .constant(nil), compact: false,
                           smallCover: hasSmallCover ? fold : nil)
        }
    }

    /// The controls stand at the bottom, so with the same height nothing in them moves.
    @Test func theSmallCoverMovesNoButton() async throws {
        let (app, player, client) = try await playing()
        let heights = [false, true].map {
            UIHostingController(rootView: Controls(player: player, client: client, hasSmallCover: $0).environment(app))
                .sizeThatFits(in: CGSize(width: 640, height: 5000)).height
        }
        #expect(heights[0] == heights[1] && heights[0] > 300, "\(heights)")
        await player.stop()
    }

    private func becomes(_ wanted: Bool, _ look: () -> Bool) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(10)
        while look() != wanted, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        return look() == wanted
    }

    /// Folding makes the open list a sheet, and opening puts it back in the cover's place.
    @Test func theListIsASheetOnlyWhenFolded() async throws {
        let (app, player, client) = try await playing()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
        let host = UIHostingController(rootView: NowPlayingView(player: player, client: client, panel: .chapters).environment(app))
        host.traitOverrides.horizontalSizeClass = .regular
        host.traitOverrides.verticalSizeClass = .regular
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let isSheet = { host.presentedViewController != nil }
        window.layoutIfNeeded()
        #expect(try await becomes(false, isSheet))
        for folded in [true, false, true] {
            host.traitOverrides.horizontalSizeClass = folded ? .compact : .regular
            window.frame.size = folded ? CGSize(width: 466, height: 678) : CGSize(width: 669, height: 951)
            #expect(try await becomes(folded, isSheet), "folded \(folded)")
        }
        await player.stop()
    }
}
