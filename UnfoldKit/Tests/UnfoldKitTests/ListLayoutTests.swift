import Foundation
import Testing
@testable import UnfoldKit

/// The listener's own order of the lists, and what is on.
struct ListLayoutTests {
    @Test func aNewListenerStartsWithSix() {
        #expect(ListLayout().shown == [.series, .authors, .ebooks, .new, .upNext, .downloads])
        #expect(ListLayout().rows.suffix(3) == [.narrators, .lists, .bookmarks])
        let defaults = MemoryDefaults()
        ListLayout.settle(in: defaults, hadUnfold: false)
        #expect(ListLayout(from: defaults) == ListLayout())
        // The next start, signed in by then, is no reason for the old boxes.
        ListLayout.settle(in: defaults, hadUnfold: true)
        #expect(ListLayout(from: defaults) == ListLayout())
    }

    /// The version before New kept a choice only once something was changed.
    @Test func whoHasUnfoldKeepsEveryBoxAndGetsNew() {
        let untouched = MemoryDefaults()
        ListLayout.settle(in: untouched, hadUnfold: true)
        #expect(ListLayout(from: untouched).shown == [.series, .authors, .narrators, .lists, .upNext, .downloads, .bookmarks, .ebooks, .new])
        let changed = MemoryDefaults()
        changed.set(["bookmarks", "-series", "authors", "narrators", "lists", "upNext", "downloads"], forKey: "libraryLists")
        ListLayout.settle(in: changed, hadUnfold: true)
        var layout = ListLayout(from: changed)
        #expect(layout.shown == [.bookmarks, .authors, .narrators, .lists, .upNext, .downloads, .ebooks, .new] && !layout[.series])
        // Turned off it stays off.
        layout[.new] = false
        layout.keep(in: changed)
        ListLayout.settle(in: changed, hadUnfold: true)
        #expect(ListLayout(from: changed) == layout)
    }

    /// Kept by the version before Ebooks came: it is on and comes last, and nothing else moves or changes.
    @Test func whoArrangedTheBoxesGetsEbooksAfterThem() {
        let defaults = MemoryDefaults()
        defaults.set(["upNext", "-new", "authors", "-narrators", "series", "downloads", "-lists", "-bookmarks"], forKey: "libraryLists")
        ListLayout.settle(in: defaults, hadUnfold: true)
        var layout = ListLayout(from: defaults)
        #expect(layout.rows == [.upNext, .new, .authors, .narrators, .series, .downloads, .lists, .bookmarks, .ebooks])
        #expect(layout.shown == [.upNext, .authors, .series, .downloads, .ebooks])
        layout[.ebooks] = false
        layout.keep(in: defaults)
        #expect(ListLayout(from: defaults) == layout)
    }

    /// Nothing can be turned on or off there, so none may be missing.
    @Test func theMacsSidebarHasEveryList() {
        #expect(ListLayout.sidebar.count == ListLayout().rows.count && Set(ListLayout.sidebar) == Set(ListLayout().rows))
    }

    @Test func listsMoveAsAListMovesThem() {
        var layout = ListLayout()
        var list = layout.rows
        let two = list.remove(at: 1), four = list.remove(at: 3)
        list.insert(contentsOf: [two, four], at: 5 - 1)
        layout.move(from: [1, 4], to: 6)
        #expect(layout.rows == list && layout.shown == list.filter { layout[$0] })
    }

    @Test func whatIsHiddenKeepsItsPlace() {
        var layout = ListLayout()
        layout[.authors] = false
        #expect(layout.shown == [.series, .ebooks, .new, .upNext, .downloads])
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
        layout[.narrators] = true
        layout.move(from: [6], to: 0)
        layout.keep(in: defaults)
        #expect(ListLayout(from: defaults) == layout)
        #expect(ListLayout(from: defaults).shown == [.narrators, .series, .authors, .ebooks, .new, .downloads])
    }

    /// Kept by another version of Unfold: one list it doesn't know, one twice, the books, and some it never heard of.
    @Test func aStrangeChoiceStillHasEveryListOnce() {
        let layout = ListLayout(kept: ["-lists", "somethingNew", "books", "upNext", "-upNext"])
        #expect(layout.rows == [.lists, .upNext, .series, .authors, .ebooks, .new, .downloads, .narrators, .bookmarks])
        #expect(!layout[.lists] && layout[.upNext] && layout[.series])
    }
}
