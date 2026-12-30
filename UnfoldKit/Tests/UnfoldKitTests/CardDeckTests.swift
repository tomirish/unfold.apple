import Testing
@testable import UnfoldKit

/// Which card is on the screen, and that none moves under a finger.
struct CardDeckTests {
    private func opened(_ ids: [String]) -> CardDeck {
        var deck = CardDeck()
        deck.open(ids)
        return deck
    }

    @Test func theLatestHeardIsFirstAndOnTheScreen() {
        let deck = opened(["a", "b", "c"])
        #expect(deck.ids == ["a", "b", "c"] && deck.chosen == "a")
        #expect(opened([]).chosen == nil)
    }

    @Test func startingAnotherBookMovesNothingUntilThePageIsOpenedAgain() {
        var deck = opened(["a", "b", "c"])
        deck.show("b")
        deck.started("b")
        deck.follow(["b", "a", "c"])
        #expect(deck.ids == ["a", "b", "c"] && deck.chosen == "b")
        // On to the next card, and to that book's page and back.
        deck.show("c")
        deck.open(["b", "a", "c"])
        #expect(deck.ids == ["b", "a", "c"] && deck.chosen == "c")
    }

    @Test func aBookStartedElsewhereIsShownTheNextTime() {
        var deck = opened(["a", "b", "c"])
        deck.show("b")
        deck.follow(["c", "a", "b"])
        #expect(deck.chosen == "b")
        deck.open(["c", "a", "b"])
        #expect(deck.chosen == "c")
        // And only once.
        deck.show("a")
        deck.open(["c", "a", "b"])
        #expect(deck.chosen == "a")
    }

    @Test func aNewBookComesLastAndAFinishedOneMakesRoomForItsNeighbour() {
        var deck = opened(["a", "b", "c"])
        deck.show("b")
        deck.follow(["d", "a", "b", "c"])
        #expect(deck.ids == ["a", "b", "c", "d"] && deck.chosen == "b")
        deck.follow(["d", "a", "c"])
        #expect(deck.ids == ["a", "c", "d"] && deck.chosen == "c")
        deck.show("d")
        deck.follow(["a", "c"])
        #expect(deck.chosen == "c")
        deck.follow([])
        #expect(deck.ids.isEmpty && deck.chosen == nil)
        // The library is there again.
        deck.follow(["b", "a"])
        #expect(deck.ids == ["b", "a"] && deck.chosen == "b")
    }

    @Test func aCardThatIsNotThereCannotBeShown() {
        var deck = opened(["a"])
        deck.show("z")
        #expect(deck.chosen == "a")
    }
}
