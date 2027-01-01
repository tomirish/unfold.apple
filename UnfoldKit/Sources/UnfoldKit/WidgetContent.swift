import Foundation

/// What the widgets show. The app writes it, the widgets only read it: they never sign in or ask
/// the server. No token, address or name of a person belongs in here.
public enum WidgetContent: Codable, Equatable, Sendable {
    case signedOut, nothingStarted
    case book(WidgetBook)

    public var book: WidgetBook? {
        if case .book(let book) = self { book } else { nil }
    }

    /// The books whose covers the widgets show, the one on top first.
    public var bookIDs: [String] { book.map { [$0.id] + ($0.next ?? []).map(\.id) } ?? [] }
}

/// A book that plays after the one on top, on the large widget.
public struct WidgetNext: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    @BookTitle public var title: String
    public let author: String

    public init(id: String, title: String, author: String) {
        self.id = id
        _title = BookTitle(wrappedValue: title)
        self.author = author
    }

    /// As many as the large widget has room for.
    public static let most = 3
}

/// The book the widgets are about: the one loaded, or else the one heard last.
public struct WidgetBook: Codable, Equatable, Sendable {
    public let id: String
    @BookTitle public var title: String
    public let author: String
    public var place: Double
    public let duration: Double
    public let speed: Double
    public var isPlaying: Bool
    public var written: Date
    /// Why the last try to play it didn't work.
    public var failure: String?
    /// The books that play next, three at most. Nil in a file from before the large widget.
    public var next: [WidgetNext]?

    public init(id: String, title: String, author: String, place: Double, duration: Double, speed: Double,
                isPlaying: Bool, written: Date, failure: String? = nil, next: [WidgetNext]? = nil) {
        self.id = id
        _title = BookTitle(wrappedValue: title)
        self.author = author
        self.place = place
        self.duration = duration
        self.speed = speed
        self.isPlaying = isPlaying
        self.written = written
        self.failure = failure
        self.next = next
    }

    /// Time left at the book's speed, as Now Playing counts it. Never a number that can't be shown,
    /// whatever the file says: a widget that crashes stays grey.
    public var remaining: Double { min(max(0, duration - place) / (isBegun && speed > 0 ? speed : 1), 36_000_000) }
    /// One not begun has its length, which no speed changes and which is not "left".
    public var isBegun: Bool { place > 0 }
    public var left: String { !isBegun ? DurationText.length(remaining) : remaining > 0 ? DurationText.length(remaining) + " left" : duration > 0 ? "Finished" : "In Progress" }
    /// How much of the book was heard, 0 to 1.
    public var heard: Double { min(1, max(0, place / max(1, duration))) }

    /// The same in one unit, for the round widget: "10 h", or "45 min" under an hour.
    public var hoursLeft: String {
        let minutes = Int((remaining / 60).rounded())
        return minutes < 60 ? DurationText.length(remaining) : "\((minutes + 30) / 60) h"
    }

    /// A failure's first few words, which is all a widget has room for.
    public static func short(_ failure: String) -> String {
        String(failure.prefix { !".:".contains($0) })
    }

    /// The book as it is at `date` if it has played on since it was written.
    func playedOn(to date: Date) -> WidgetBook {
        var book = self
        book.place = min(duration, place + max(0, date.timeIntervalSince(written)) * speed)
        return book
    }
}

extension WidgetContent {
    /// What to show from `date` on.
    public struct Entry: Equatable, Sendable {
        public let date: Date
        public let content: WidgetContent
    }

    /// WidgetKit asks for entries at least about five minutes apart.
    static let step: TimeInterval = 300
    /// How long after it was written a book is taken to be playing still.
    static let horizon: TimeInterval = 3600
    /// The app writes a playing book again this often, well inside the horizon.
    static let renewal: TimeInterval = 1800
    /// When a widget looks at the file again by itself, should a word from the app get lost.
    public static let recheck: TimeInterval = 4 * 3600
    /// The same while the file can't be read: before the first unlock after a restart, say.
    public static let retry: TimeInterval = 900

    /// A playing book moves on every five minutes, for an hour after the app last wrote it. Then it
    /// offers Play at the last place known: if Unfold were still there it would have written again.
    public func entries(from now: Date) -> [Entry] {
        guard case .book(let book) = self else { return [Entry(date: now, content: self)] }
        var stopped = book
        stopped.isPlaying = false
        if book.failure != nil {
            var calm = stopped
            calm.failure = nil
            let end = book.written + Self.step
            return now < end ? [Entry(date: now, content: self), Entry(date: end, content: .book(calm))]
                : [Entry(date: now, content: .book(calm))]
        }
        // A clock set back since it was written adds nothing to the hour.
        let end = min(book.written, now) + Self.horizon
        guard book.isPlaying, now < end else { return [Entry(date: now, content: .book(stopped))] }
        return stride(from: now, to: end, by: Self.step).map { Entry(date: $0, content: .book(book.playedOn(to: $0))) }
            + [Entry(date: end, content: .book(stopped))]
    }

    /// Whether the widgets need this, after `old` was written: something other than a book playing
    /// on as expected, or time to say that it still does.
    public func isNews(after old: WidgetContent?) -> Bool {
        guard case .book(let new) = self, case .book(let book)? = old else { return self != old }
        var expected = new.isPlaying ? book.playedOn(to: new.written) : book
        if new.isPlaying, !(0..<Self.renewal).contains(new.written.timeIntervalSince(book.written)) { return true }
        if abs(new.place - expected.place) > (new.isPlaying ? 60 : 1) { return true }
        expected.place = new.place
        expected.written = new.written
        return new != expected
    }
}

/// The folder the app shares with its widgets: one file, up to four small covers, and the color the
/// listener picked.
public struct WidgetFolder: Sendable {
    public static let group = "group.net.tomirish.unfold"
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Nil when the app was signed without the App Group.
    public static func shared() -> WidgetFolder? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            .map { WidgetFolder(root: $0.appending(path: "Widget", directoryHint: .isDirectory)) }
    }

    var file: URL { root.appending(path: "widget.json", directoryHint: .notDirectory) }

    var colorFile: URL { root.appending(path: "color.json", directoryHint: .notDirectory) }

    private func coverURL(for bookID: String) -> URL {
        root.appending(path: "cover-\(DownloadStore.safe(bookID)).jpg", directoryHint: .notDirectory)
    }

    /// Nil when there is no file yet, or not one that can be read.
    public func read() -> WidgetContent? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(WidgetContent.self, from: $0) }
    }

    /// Writes the file, and lets go of the covers of all other books.
    public func write(_ content: WidgetContent) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(content).write(to: file, options: Self.options)
        let kept = [file.lastPathComponent, colorFile.lastPathComponent] + content.bookIDs.map { coverURL(for: $0).lastPathComponent }
        for name in try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false)) where !kept.contains(name) {
            try FileManager.default.removeItem(at: root.appending(path: name))
        }
    }

    /// The color picked for the app. Nil when none was.
    public func color() -> Shades? {
        (try? Data(contentsOf: colorFile)).flatMap { try? JSONDecoder().decode(Shades.self, from: $0) }
    }

    /// Of this device, so it stays when the account goes.
    public func writeColor(_ shades: Shades?) throws {
        if let shades {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(shades).write(to: colorFile, options: Self.options)
        } else if FileManager.default.fileExists(atPath: colorFile.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: colorFile)
        }
    }

    public func cover(for bookID: String) -> Data? { try? Data(contentsOf: coverURL(for: bookID)) }

    /// Keeps a cover, unless its book has left the widgets while it was fetched.
    public func writeCover(_ image: Data, for bookID: String) throws {
        guard read()?.bookIDs.contains(bookID) == true else { return }
        try image.write(to: coverURL(for: bookID), options: Self.options)
    }

    /// The Lock Screen shows a book too, so the file can be read once the phone was unlocked.
    private static let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
}

/// The address a tap on a widget opens the app with. WidgetKit hands it to the app itself, so the
/// scheme is not registered and no other app can use it.
public enum WidgetLink {
    public static func url(for bookID: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "unfold"
        parts.host = "book"
        parts.queryItems = [URLQueryItem(name: "id", value: bookID)]
        return parts.url
    }

    public static func bookID(in url: URL) -> String? {
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard parts?.scheme == "unfold", parts?.host == "book" else { return nil }
        return parts?.queryItems?.first { $0.name == "id" }?.value
    }
}
