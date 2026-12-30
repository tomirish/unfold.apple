import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// The five buttons under Play, in one strip.
@MainActor
@Suite(.serialized)
struct PlayerStripTests {
    @Test(arguments: [(5, [5]), (3, [3, 2]), (1, [1, 1, 1, 1, 1])])
    func thePartsFillTheStripAndNeverOverlap(columns: Int, rows: [Int]) {
        let bounds = CGRect(x: 10, y: 20, width: 318, height: 180)
        let frames = StripLayout.frames(5, columns: columns, in: bounds)
        #expect(frames.reduce(0) { $0 + $1.width * $1.height }.rounded() == bounds.width * bounds.height)
        #expect(frames.reduce(frames[0]) { $0.union($1) }.integral == bounds)
        for (index, frame) in frames.enumerated() {
            #expect(frames[(index + 1)...].allSatisfy { let both = $0.intersection(frame); return both.isNull || both.width < 0.01 || both.height < 0.01 })
        }
        #expect(Dictionary(grouping: frames, by: \.minY).sorted { $0.key < $1.key }.map(\.value.count) == rows)
    }

    @Test func whatIsOnTakesTheAccent() {
        func on(_ speed: Double = 1, _ sleep: SleepTimer = .off, _ open: PlayerPanel? = nil, boost: Bool = false, isElsewhere: Bool = false) -> [StripPart] {
            StripPart.allCases.filter { $0.isOn(speed: speed, boost: boost, sleep: sleep, isElsewhere: isElsewhere, open: open) }
        }
        #expect(on() == [] && on(1.25) == [.speed] && on(boost: true) == [.speed])
        #expect(on(1, .remaining(60)) == [.sleep] && on(1, .endOfChapter(3)) == [.sleep] && on(1, .off, .sleep) == [.sleep])
        #expect(on(1, .off, .chapters) == [.chapters] && on(1, .off, .upNext) == [.upNext] && on(isElsewhere: true) == [.airPlay])
        // Opened from the menu above.
        #expect(on(1, .off, .details) == [] && on(1, .off, .history) == [] && on(1, .off, .bookmarks) == [])
    }

    @Test func anotherOutputIsAnyButTheDevicesOwn() {
        #expect(!RoutePicker.isElsewhere([.builtInSpeaker]) && !RoutePicker.isElsewhere([.builtInReceiver]) && !RoutePicker.isElsewhere([]))
        #expect(RoutePicker.isElsewhere([.airPlay]) && RoutePicker.isElsewhere([.bluetoothA2DP]) && RoutePicker.isElsewhere([.builtInSpeaker, .airPlay]))
    }

    private func playing() async throws -> (app: AppModel, player: Player, engine: SilentEngine) {
        let engine = SilentEngine()
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: SmallServer(), downloadStore: store) { engine }
        await app.start()
        let player = try #require(app.player)
        await player.play("b1")
        player.setSpeed(1)
        player.setSleep(.off)
        return (app, player, engine)
    }

    private func height(_ player: Player, width: CGFloat, size: DynamicTypeSize = .large) -> CGFloat {
        let strip = PlayerStrip(player: player, panel: .constant(nil)).dynamicTypeSize(size)
        return UIHostingController(rootView: strip).sizeThatFits(in: CGSize(width: width, height: 5000)).height.rounded()
    }

    /// The widths: the player beside the pages on a Duo that stands up, the smallest iPhone, a folded Duo, the
    /// iPhone 16 Pro, an iPad.
    @Test(arguments: [303.0, 343, 350, 370, 608]) func fiveInARowWithATimerOverAnHourToo(width: Double) async throws {
        let (_, player, _) = try await playing()
        #expect(height(player, width: width) == 62)
        player.setSleep(.remaining(3900))
        player.setSpeed(1.75)
        #expect(height(player, width: width) == 62)
        player.settings.hasButtonWords = false
        defer { player.settings.hasButtonWords = true }
        #expect(height(player, width: width) == 48)
        await player.stop()
    }

    /// Two steps above the usual size there is still one row on a folded Duo.
    @Test func largerTextTakesTwoRowsAndTheLargestARowForEach() async throws {
        let (_, player, _) = try await playing()
        let one = height(player, width: 350, size: .xxLarge), two = height(player, width: 343, size: .xxxLarge)
        #expect(one < 70 && two >= 2 * 62 && two < 3 * 62, "\(one), \(two)")
        // With room there is no need to.
        #expect(height(player, width: 608, size: .xxxLarge) < 2 * 62)
        // The words stay at the largest sizes.
        defer { player.settings.hasButtonWords = true }
        for hasWords in [true, false] {
            player.settings.hasButtonWords = hasWords
            let five = height(player, width: 343, size: .accessibility5)
            #expect(five >= 5 * 44 && five > two, "\(five)")
        }
        await player.stop()
    }

    /// The cover in the room the controls leave: on a folded Duo, the iPhone 16 Pro and the smallest iPhone.
    @Test(arguments: [(CGSize(width: 382, height: 644), true, 320.0), (CGSize(width: 402, height: 724), false, 360), (CGSize(width: 375, height: 603), true, 270)])
    func theCoverIsLarge(space: CGSize, compact: Bool, atLeast: Double) async throws {
        let (app, player, _) = try await playing()
        let client = try #require(app.client)
        defer { player.settings.hasButtonWords = true }
        var sizes: [CGFloat] = []
        for hasWords in [true, false] {
            player.settings.hasButtonWords = hasWords
            let controls = PlayerControls(player: player, client: client, bookmarks: nil, panel: .constant(nil), compact: compact, isMoreInBar: !compact)
                .environment(app).environment(\.horizontalSizeClass, .compact)
            let height = UIHostingController(rootView: controls).sizeThatFits(in: CGSize(width: space.width, height: 5000)).height
            sizes.append(PlayerColumn.cover(in: space, beside: height, largest: 800))
        }
        #expect(sizes[0] >= atLeast && sizes[1] >= sizes[0] && sizes[1] <= space.width - 32, "\(sizes)")
        await player.stop()
    }

    /// Reads the place, so it is drawn again whenever that moves.
    private struct Follower: View {
        let player: Player
        var body: some View {
            let _ = Redraws.count("Follower")
            Text("\(player.elapsed)")
        }
    }

    private struct Controls: View {
        let player: Player
        let client: ABSClient
        @State private var panel: PlayerPanel?
        var body: some View {
            VStack {
                Follower(player: player)
                PlayerControls(player: player, client: client, bookmarks: nil, panel: $panel, compact: false)
            }
        }
    }

    /// A menu that is drawn again while it is open can lose the choice under the finger.
    @Test func aBookThatPlaysDoesNotDrawItAgain() async throws {
        let (app, player, engine) = try await playing()
        let client = try #require(app.client)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Controls(player: player, client: client).environment(app))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        #expect(Redraws.counts["PlayerStrip", default: 0] > 0)
        var second = 0.0
        func tick() async throws {
            let seen = Redraws.counts["Follower", default: 0]
            second += 1
            engine.reach(5000 + second)
            await player.tick()
            let end = ContinuousClock.now + .seconds(5)
            while Redraws.counts["Follower", default: 0] == seen, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
            try #require(Redraws.counts["Follower", default: 0] > seen)
        }
        // Once in an app's life, for a moment after the first tick, SwiftUI draws a view again that did not change.
        var before: Int
        let settled = ContinuousClock.now + .seconds(5)
        repeat {
            before = Redraws.counts["PlayerStrip", default: 0]
            try await tick()
        } while Redraws.counts["PlayerStrip", default: 0] != before && ContinuousClock.now < settled
        before = Redraws.counts["PlayerStrip", default: 0]
        for _ in 1...5 { try await tick() }
        #expect(Redraws.counts["PlayerStrip", default: 0] == before)
        await player.stop()
    }
}
