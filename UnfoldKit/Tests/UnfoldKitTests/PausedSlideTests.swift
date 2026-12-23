import Testing
@testable import UnfoldKit

@MainActor
struct PausedSlideTests {
    /// Each move made while paused reaches the server without waiting for the next play.
    @Test func everyMoveWhilePausedIsSent() async {
        let rig = PlayerRig()
        rig.api.startAt = 10
        let player = rig.player()
        await player.play("book")
        await rig.listen(player, 3)
        await player.pause()
        for place in [40.0, 49, 0, 25] {
            rig.clock.advance(6)
            player.slide(to: place, in: player.chapterSpan)
            for _ in 0..<100 where rig.api.startAt != place { try? await Task.sleep(for: .milliseconds(10)) }
            #expect(rig.api.startAt == place)
        }
    }
}
