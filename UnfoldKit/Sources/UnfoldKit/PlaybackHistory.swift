import Foundation
import Observation

/// One line of a book's history: the place moved, and not by playing on.
public struct HistoryLine: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// Small moves of the listener's in a row.
        case skip
        /// One move further than that.
        case jump
        /// Unfold went to where another device had got to.
        case otherDevice
        /// The sleep timer stopped the book here.
        case slept
        /// Back a little at Play, after a stop or after sleep.
        case rewind
        /// Marked as finished.
        case finished
    }

    public let id: UUID
    public let kind: Kind
    public let at: Date
    public let from: Double
    public let to: Double

    init(_ kind: Kind, at: Date, from: Double, to: Double) {
        (id, self.kind, self.at, self.from, self.to) = (UUID(), kind, at, from, to)
    }
}

/// Where the listener was in each book and when, for undoing a jump. Kept on this phone alone, for
/// 30 days: no server is told or asked.
@MainActor
@Observable
public final class PlaybackHistory {
    /// The book whose lines these are, newest first.
    public private(set) var bookID: String?
    public private(set) var lines: [HistoryLine] = []

    /// A move this short is a skip, and skips this close together are one line. Both in seconds.
    private static let skip = 60.0, row = 30.0
    private static let most = 100, days = 30.0

    private let folder: URL
    private let now: @MainActor () -> Date
    private let write: (Data, URL) throws -> Void

    init(folder: URL, now: @escaping @MainActor () -> Date = { Date() },
         write: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {
        self.folder = folder
        self.now = now
        self.write = write
        tidyUp()
    }

    /// Shows this book's lines from here on.
    public func open(_ bookID: String) {
        self.bookID = bookID
        lines = fresh(at: url(of: bookID))
    }

    /// The listener moved the place.
    func moved(in bookID: String, from: Double, to: Double) {
        note(abs(to - from) <= Self.skip ? .skip : .jump, in: bookID, from: from, to: to)
    }

    func note(_ kind: HistoryLine.Kind, in bookID: String, from: Double, to: Double) {
        let isMove = kind != .slept && kind != .finished
        if isMove, abs(to - from) < 1 { return }
        if self.bookID != bookID { open(bookID) }
        var from = from
        if kind == .skip, let last = lines.first, last.kind == .skip, now().timeIntervalSince(last.at) <= Self.row {
            from = last.from
            lines.removeFirst()
        }
        // Every Play may go back a little. In a row the last one is enough, or they push the jumps out.
        if kind == .rewind, lines.first?.kind == .rewind { lines.removeFirst() }
        // Skipped there and back again: nothing to undo.
        if !isMove || abs(to - from) >= 1 { lines.insert(HistoryLine(kind, at: now(), from: from, to: to), at: 0) }
        lines = Array(lines.prefix(Self.most))
        save()
    }

    /// For signing out: nothing of it stays.
    public func forgetAll() {
        bookID = nil
        lines = []
        try? FileManager.default.removeItem(at: folder)
    }

    private func save() {
        guard let bookID, let data = try? JSONEncoder().encode(lines) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? write(data, url(of: bookID))
    }

    private func fresh(at url: URL) -> [HistoryLine] {
        guard let data = try? Data(contentsOf: url),
              let kept = try? JSONDecoder().decode([Lenient<HistoryLine>].self, from: data) else { return [] }
        return kept.compactMap(\.value).filter { now().timeIntervalSince($0.at) <= Self.days * 86_400 }
    }

    /// Books not listened to for so long that none of their lines are left.
    private func tidyUp() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where fresh(at: file).isEmpty { try? FileManager.default.removeItem(at: file) }
    }

    private func url(of bookID: String) -> URL {
        folder.appending(path: DownloadStore.safe(bookID) + ".json", directoryHint: .notDirectory)
    }
}

extension DownloadStore {
    /// Among the downloads, so that `claim` clears it for someone else.
    var historyFolder: URL { root.appending(path: ".history", directoryHint: .isDirectory) }
}

extension PlaybackHistory {
    public convenience init(store: DownloadStore) { self.init(folder: store.historyFolder) }
}

extension Player {
    /// Goes to where the listener was before what this line tells of. That is a line again.
    public func go(to line: HistoryLine) { seek(to: line.from) }
}
