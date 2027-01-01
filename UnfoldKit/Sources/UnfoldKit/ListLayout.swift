import Foundation

/// The lists of the Library in the listener's order, and which of them are on: one choice for the boxes on
/// the page and for the line they become. The books are always there and not among them.
public struct ListLayout: Equatable, Sendable {
    public typealias List = BookLayouts.Screen

    /// Every list there is, in the order the page has them at first, and those a new listener has to turn on.
    static let all: [List] = [.series, .authors, .ebooks, .new, .upNext, .downloads, .narrators, .lists, .bookmarks]
    private static let offAtFirst: Set<List> = [.narrators, .lists, .bookmarks]
    /// The Mac's sidebar has room for every list, in an order of its own.
    public static let sidebar: [List] = [.series, .authors, .narrators, .lists, .upNext, .downloads, .bookmarks, .new, .ebooks]
    /// What everybody had before New came.
    private static let beforeNew: [List] = [.series, .authors, .narrators, .lists, .upNext, .downloads, .bookmarks]
    /// All of them, those that are off too.
    public private(set) var rows = Self.all
    private var off = Self.offAtFirst
    /// Those that are on, in their order.
    public var shown: [List] { rows.filter { self[$0] } }

    public init() {}

    /// From what was kept: a list's name, with a minus before it when it is off. A list this Unfold doesn't know
    /// is passed over, and one that is new to the listener comes last.
    init(kept: [String]) {
        rows = []
        off = []
        for text in kept {
            let isOff = text.hasPrefix("-")
            guard let list = List(rawValue: isOff ? String(text.dropFirst()) : text), Self.all.contains(list), !rows.contains(list) else { continue }
            rows.append(list)
            self[list] = !isOff
        }
        rows += Self.all.filter { !rows.contains($0) }
    }

    var kept: [String] { rows.map { self[$0] ? $0.rawValue : "-" + $0.rawValue } }

    public subscript(list: List) -> Bool {
        get { !off.contains(list) }
        set { if newValue { off.remove(list) } else { off.insert(list) } }
    }

    /// Moves lists as a list's drag to reorder gives them.
    public mutating func move(from offsets: IndexSet, to offset: Int) {
        let moving = offsets.map { rows[$0] }
        let place = offset - offsets.count { $0 < offset }
        rows.removeAll(where: moving.contains)
        rows.insert(contentsOf: moving, at: place)
    }
}

extension ListLayout {
    private static let key = "libraryLists"

    /// As it was kept on this device.
    public init(from defaults: UserDefaults) {
        self = defaults.stringArray(forKey: Self.key).map(Self.init(kept:)) ?? Self()
    }

    /// Once for each start, before anything reads the lists. Until New came nothing was kept while a listener changed
    /// nothing: whoever had Unfold by then keeps the boxes they know, with New after them.
    public static func settle(in defaults: UserDefaults, hadUnfold: Bool) {
        guard defaults.stringArray(forKey: key) == nil else { return }
        (hadUnfold ? Self(kept: beforeNew.map(\.rawValue)) : Self()).keep(in: defaults)
    }

    public func keep(in defaults: UserDefaults) { defaults.set(kept, forKey: Self.key) }
}
