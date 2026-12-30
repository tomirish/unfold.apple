import Foundation
import Testing
@testable import UnfoldKit

/// The listener's own order of the lists, and what is on.
struct ListLayoutTests {
    @Test func aNewListenerHasAllSeven() {
        #expect(ListLayout().shown == [.series, .authors, .narrators, .lists, .upNext, .downloads, .bookmarks])
    }

    @Test func listsMoveAsAListMovesThem() {
        var layout = ListLayout()
        var list = layout.rows
        let two = list.remove(at: 1), four = list.remove(at: 3)
        list.insert(contentsOf: [two, four], at: 5 - 1)
        layout.move(from: [1, 4], to: 6)
        #expect(layout.rows == list && layout.shown == list)
    }

    @Test func whatIsHiddenKeepsItsPlace() {
        var layout = ListLayout()
        layout[.authors] = false
        #expect(layout.shown == [.series, .narrators, .lists, .upNext, .downloads, .bookmarks])
        layout[.authors] = true
        #expect(layout == ListLayout())
        for list in ListLayout.all { layout[list] = false }
        #expect(layout.shown.isEmpty && layout.rows == ListLayout.all)
    }

    @Test func theChoiceSurvivesARestart() {
        let defaults = MemoryDefaults()
        #expect(ListLayout(from: defaults) == ListLayout())
        var layout = ListLayout()
        layout[.upNext] = false
        layout.move(from: [5], to: 0)
        layout.keep(in: defaults)
        #expect(ListLayout(from: defaults) == layout)
        #expect(ListLayout(from: defaults).shown == [.downloads, .series, .authors, .narrators, .lists, .bookmarks])
    }

    /// Kept by another version of Unfold: one list it doesn't know, one twice, the books, and some it never heard of.
    @Test func aStrangeChoiceStillHasEveryListOnce() {
        let layout = ListLayout(kept: ["-lists", "somethingNew", "books", "upNext", "-upNext"])
        #expect(layout.rows == [.lists, .upNext, .series, .authors, .narrators, .downloads, .bookmarks])
        #expect(!layout[.lists] && layout[.upNext] && layout[.series])
    }
}
