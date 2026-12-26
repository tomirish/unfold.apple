import Foundation

/// A row on Home.
public enum HomeRow: Hashable, Sendable {
    case continueListening, upNext, continueSeries, recentlyAdded, discover, listenAgain, downloaded, thisWeek
    /// A collection or playlist the listener chose.
    case list(BookList.ID)

    /// Every row there is but the lists, in the order Home has them at first.
    static let all: [HomeRow] = [.continueListening, .upNext, .continueSeries, .recentlyAdded, .discover, .listenAgain, .downloaded, .thisWeek]
    var isOnAtFirst: Bool { ![.listenAgain, .downloaded, .thisWeek].contains(self) }

    /// What it is kept under.
    var key: String { if case .list(let id) = self { Self.listKey + id } else { "\(self)" } }
    private static let listKey = "list "

    init?(key: String) {
        if key.hasPrefix(Self.listKey) {
            self = .list(String(key.dropFirst(Self.listKey.count)))
            return
        }
        guard let row = Self.all.first(where: { $0.key == key }) else { return nil }
        self = row
    }
}

/// The rows of Home in the listener's order, and which of them are on.
public struct HomeLayout: Equatable, Sendable {
    /// All of them, those that are off too.
    public private(set) var rows = HomeRow.all
    private var off = Set(HomeRow.all.filter { !$0.isOnAtFirst })

    public init() {}

    /// From what was kept: a row's key, with a minus before it when it is off. A row this Unfold doesn't know
    /// is passed over, and one that is new to the listener comes last.
    init(kept: [String]) {
        rows = []
        for text in kept {
            let isOff = text.hasPrefix("-")
            guard let row = HomeRow(key: isOff ? String(text.dropFirst()) : text), !rows.contains(row) else { continue }
            rows.append(row)
            self[row] = !isOff
        }
        rows += HomeRow.all.filter { !rows.contains($0) }
    }

    var kept: [String] { rows.map { self[$0] ? $0.key : "-" + $0.key } }

    /// Whether a row is on. Continue Listening always is.
    public subscript(row: HomeRow) -> Bool {
        get { row == .continueListening || !off.contains(row) }
        set { if newValue { off.remove(row) } else if row != .continueListening { off.insert(row) } }
    }

    /// A list just chosen comes after the last row that is on.
    mutating func add(_ row: HomeRow) {
        guard !rows.contains(row) else { return }
        rows.insert(row, at: (rows.lastIndex { self[$0] } ?? 0) + 1)
    }

    mutating func remove(_ row: HomeRow) {
        rows.removeAll { $0 == row }
        off.remove(row)
    }

    /// Moves rows as a list's drag to reorder gives them.
    public mutating func move(from offsets: IndexSet, to offset: Int) {
        let moving = offsets.map { rows[$0] }
        let place = offset - offsets.count { $0 < offset }
        rows.removeAll(where: moving.contains)
        rows.insert(contentsOf: moving, at: place)
    }
}

extension HomeRow {
    /// Rows two by two, for a wide page. This Week is a line of text and has one to itself, after the pair it
    /// would have broken up.
    public static func pairs(_ rows: [HomeRow]) -> [[HomeRow]] {
        var lines: [[HomeRow]] = [], half: HomeRow?, isWeekWaiting = false
        for row in rows {
            if row == .thisWeek {
                if half == nil { lines.append([row]) } else { isWeekWaiting = true }
            } else if let first = half {
                lines.append([first, row])
                half = nil
                if isWeekWaiting { lines.append([.thisWeek]) }
                isWeekWaiting = false
            } else {
                half = row
            }
        }
        if let half { lines.append([half]) }
        if isWeekWaiting { lines.append([.thisWeek]) }
        return lines
    }
}
