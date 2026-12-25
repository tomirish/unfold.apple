import Foundation
import Testing
@testable import UnfoldKit

@MainActor
struct PageTurnTests {
    private final class Clock {
        var time = Date(timeIntervalSince1970: 0)
        var waits: [TimeInterval] = []
    }

    private let clock = Clock()

    private func turn() -> PageTurn {
        let clock = clock
        return PageTurn(now: { clock.time }) { seconds in
            clock.waits.append(seconds)
            clock.time += seconds
        }
    }

    @Test func aTappedPageGoesAllTheWayAndLies() async {
        let page = turn()
        #expect(page.isStill && page.number == 0)
        page.letGo(from: 0, toEarlier: true)
        #expect(page.isTurning && page.number == 1 && page.share(at: clock.time) == 0)
        let shares = stride(from: 0, through: PageTurn.length, by: 0.05).map { page.share(at: clock.time + $0) }
        #expect(shares == shares.sorted() && page.share(at: clock.time + PageTurn.length) == 1)
        await page.run()
        #expect(page.isStill && clock.waits == [PageTurn.length])
    }

    @Test func aHeldPageStaysWithTheFingerAndGoesOnFromThere() async {
        let page = turn()
        page.hold(at: 0.4)
        #expect(page.share(at: clock.time + 100) == 0.4 && !page.isStill && !page.isTurning)
        page.hold(at: 1.7)
        #expect(page.share(at: clock.time) == 1)
        page.hold(at: 0.4)
        page.letGo(toEarlier: false)
        #expect(page.share(at: clock.time) == 0.4 && page.share(at: clock.time + PageTurn.length) == 0)
        await page.run()
        #expect(page.isStill && clock.waits.count == 1 && clock.waits[0] < PageTurn.length)
    }

    /// The first page's end must not stop the second one.
    @Test func aPageTurnedBeforeTheLastOneLiesGoesOn() async {
        let clock = clock
        var page: PageTurn?
        page = PageTurn(now: { clock.time }) { _ in
            clock.time += 0.2
            page?.letGo(from: 1, toEarlier: false)
        }
        page?.letGo(from: 0, toEarlier: true)
        await page?.run()
        #expect(page?.isTurning == true && page?.number == 2)
        page = nil
    }

    @Test(arguments: [(0.6, 0.0, true), (0.4, 0, false), (0.2, 2, true), (0.8, -2, false), (0, 0, false), (1, 0, true)])
    func pastTheMiddleOrWithAFlick(share: Double, speed: Double, isEarlier: Bool) {
        #expect(PageTurn.goesToEarlier(from: share, speed: speed) == isEarlier)
    }
}
