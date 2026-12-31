import Foundation

/// One play of one book, as this device heard it. It is on disk whenever the server is missing any
/// of it, so nothing heard depends on a call getting through or on Unfold staying open.
struct ListeningRecord: Codable, Sendable, Equatable, Identifiable {
    /// What POST /api/session/local gets: the place, when it was heard, and the listening not
    /// already reported on an open session.
    var session: LocalSession
    /// Seconds heard that the server has not taken yet.
    var unsent: Double = 0
    /// The place has moved since the server last took it.
    var isPlaceUnsent = false
    var reachedEnd = false
    /// What the server had when this device last knew, before any of this was heard.
    var base: KnownPlace?
    /// Seconds heard since this device went on without knowing where the server had got to; nil
    /// once it knows.
    var unchecked: Double?
    /// The listener called the book finished, or not finished after all, and the server is still to be told.
    var mark: Bool?
    /// When a book marked as finished again was finished before, in milliseconds since 1970.
    var finishedAt: Double?

    /// This much heard is somebody listening here: it then counts as newer than what another
    /// device did meanwhile. Less, and the server's place wins.
    static let decisive = 300.0

    /// The places this play has sent and got no answer for, the last one last. An answer can get lost
    /// on the way back, and then the server has one of these with nobody here knowing.
    private(set) var sentPlaces: [SentPlace]?

    /// `stamp` is what the server would write to the place if it took it now.
    mutating func noteSent(_ place: Double, stamp: Double?) {
        let new = SentPlace(place: place, stamp: stamp)
        guard sentPlaces?.last != new else { return }
        // Two hours of tries, one every 15 seconds.
        sentPlaces = Array(((sentPlaces ?? []) + [new]).suffix(500))
    }

    /// The answer for this place came. From here on the server having it says nothing about whose it is:
    /// another device may have gone back there. The others stay, as they may still reach the server.
    mutating func noteAnswered(_ place: Double) { sentPlaces?.removeAll { $0.place == place } }

    /// This play goes on from `last`, whose places may still turn up on the server.
    mutating func follow(_ last: ListeningRecord?) { sentPlaces = last?.sentPlaces }

    /// Another device's place is the start of this play now.
    mutating func forgetSent() { sentPlaces = nil }

    /// Whether another device moved the book since `base`. Told by the server's own stamp and
    /// place, never by this device's clock.
    func isBehind(_ server: MediaProgress) -> Bool {
        if abs(server.currentTime - session.currentTime) <= 1 { return false }
        // Somebody may have called the book finished there: that is not this play's doing.
        if !server.isFinished, sentPlaces?.contains(where: { $0.isWhat(server) }) == true { return false }
        guard let base else { return !server.isFinished }
        // A finished book being played again, when its place could not be read as it opened.
        if server.isFinished, base.updatedAt == 0, base.time == 0 { return false }
        // The very number this device sent last may be another one's by now: the time tells. Unless the book was
        // taken off Continue Listening since: that gives the row a new time, and no other place.
        let isOnlyHidden = server.hideFromContinueListening == true && !server.isFinished
        if let sent = base.sent, abs(server.currentTime - sent.place) <= 0.01, !sent.isWhat(server), !isOnlyHidden { return true }
        // The server gives back the very place it was sent, so any other place is another device's.
        return server.lastUpdate != base.updatedAt && abs(server.currentTime - base.time) > 0.01
    }
    /// How often in a row the server said no to it, and when last, in milliseconds since 1970.
    var refusals: Int?
    var refusedAt: Double?

    var id: String { session.id }
    var bookID: String { session.libraryItemId }
    var hasNews: Bool { isPlaceUnsent || unsent > 0 || mark != nil }
    /// A no said three times is not a passing trouble: the book was deleted there, or is closed to
    /// this person. It is kept, and tried once a day.
    var isRefused: Bool { refusals ?? 0 >= 3 }
    func mayBeSent(at now: Double) -> Bool { !isRefused || now - (refusedAt ?? 0) >= 86_400_000 }
    var place: KnownPlace {
        KnownPlace(time: session.currentTime, updatedAt: session.updatedAt, isFinished: reachedEnd)
    }
}

/// A place in a book and when it was reached, in milliseconds since 1970: by the server's clock for
/// a place the server had (0 when it was not told), by this device's for one heard here.
struct KnownPlace: Codable, Sendable, Equatable {
    var time: Double
    var updatedAt: Double
    var isFinished: Bool
    /// Set for a place this device sent, and the server took.
    var sent: SentPlace?
    /// The server has the book off Continue Listening.
    var isHidden: Bool?
    /// When the book was finished, if the server told.
    var finishedAt: Double?

    /// Where to start: here, or at the beginning when the book was finished or all but finished.
    func start(in duration: Double) -> Double { isAtEnd(of: duration) ? 0 : time }

    func isAtEnd(of duration: Double) -> Bool { isFinished || duration - time <= Self.nearEnd }

    /// Audiobookshelf calls a book finished this close to its end, in seconds.
    static let nearEnd = 10.0
}

/// A place that went out to the server.
struct SentPlace: Codable, Sendable, Equatable {
    var place: Double
    /// When the server would have taken it, by its own clock, in milliseconds since 1970. Nil when that
    /// clock wasn't known yet.
    var stamp: Double?

    init(place: Double, stamp: Double?) {
        self.place = place
        self.stamp = stamp
    }

    /// Records written before the stamps were kept hold bare numbers.
    init(from decoder: any Decoder) throws {
        if let place = try? decoder.singleValueContainer().decode(Double.self) {
            self.init(place: place, stamp: nil)
        } else {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.init(place: try values.decode(Double.self, forKey: .place), stamp: try values.decodeIfPresent(Double.self, forKey: .stamp))
        }
    }

    /// Whether what the server has is this very sending. The number alone doesn't say so: somebody else
    /// may have stopped at the same one, at another time.
    func isWhat(_ server: MediaProgress) -> Bool {
        guard abs(place - server.currentTime) <= 0.01 else { return false }
        guard let stamp, let taken = server.lastUpdate, taken > 0 else { return true }
        return abs(taken - stamp) <= Self.leeway
    }

    /// A call gives up after 15 seconds, and the server's clock is known to about as much.
    private static let leeway = 60_000.0
}

/// Where the sound of a book last stopped on this device, by its own clock.
struct HeardStop: Codable, Sendable, Equatable {
    var place: Double
    var at: Date
    /// Where the Play before went back to, if it did: the next one goes back no further.
    var wentBackTo: Double?
}

/// One person's listening on this device: the records the server is still missing, and the last
/// place known for each book. Kept apart per person, so signing in as someone else never costs
/// or mixes up anyone's listening.
struct ListeningStore: Sendable {
    let folder: URL

    /// What the server is missing, newest first.
    func records() -> [ListeningRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { ![placesURL, stopsURL].map(\.lastPathComponent).contains($0.lastPathComponent) }
            .compactMap { read(ListeningRecord.self, at: $0) }
            .sorted { $0.session.updatedAt > $1.session.updatedAt }
    }

    func record(_ id: String) -> ListeningRecord? { read(ListeningRecord.self, at: url(of: id)) }

    /// Writes a record down, or removes it once the server has everything in it.
    func save(_ record: ListeningRecord) throws {
        if record.hasNews {
            try write(record, to: url(of: record.id))
        } else {
            try? FileManager.default.removeItem(at: url(of: record.id))
        }
    }

    /// The newest place heard here that the server is missing.
    func held(of bookID: String) -> ListeningRecord? {
        records().first { $0.bookID == bookID && $0.isPlaceUnsent }
    }

    /// The book is marked as finished here, and the server doesn't know yet.
    func finishMark(of bookID: String) -> ListeningRecord? {
        records().first { $0.bookID == bookID && $0.mark == true }
    }

    /// The newest place known for a book, heard here or told by the server.
    func lastPlace(of bookID: String) -> KnownPlace? {
        newer(of: finishMark(of: bookID) == nil ? held(of: bookID) : nil, and: serverPlace(of: bookID))
    }

    /// The same for every book, with one look at the disk.
    func lastPlaces() -> [String: KnownPlace] {
        let told = places(), records = records()
        let marked = Set(records.filter { $0.mark == true }.map(\.bookID))
        let held = Dictionary(records.filter { $0.isPlaceUnsent && !marked.contains($0.bookID) }.map { ($0.bookID, $0) },
                              uniquingKeysWith: { newest, _ in newest })
        return told.merging(held.compactMapValues { newer(of: $0, and: told[$0.bookID]) }) { $1 }
    }

    private func newer(of held: ListeningRecord?, and told: KnownPlace?) -> KnownPlace? {
        guard let held else { return told }
        guard let told, held.isBehind(MediaProgress(told)) else { return held.place }
        return onServersClock(held.session.updatedAt) > told.updatedAt ? held.place : told
    }

    func serverPlace(of bookID: String) -> KnownPlace? { places()[bookID] }

    func serverPlaces() -> [String: KnownPlace] { places() }

    /// Keeps the places the server has, unless a newer one is already here.
    func note(_ new: [String: KnownPlace]) {
        Self.lock.withLock {
            var all = places()
            for (bookID, place) in new {
                let here = all[bookID]
                if place.updatedAt > here?.updatedAt ?? -1 {
                    all[bookID] = place
                } else if place.updatedAt == here?.updatedAt, here?.isFinished == true, here?.finishedAt == nil {
                    // Written down before the date was kept.
                    all[bookID]?.finishedAt = place.finishedAt
                }
            }
            try? write(all, to: placesURL)
        }
    }

    /// The server took a place heard here. It stamped it by its own clock, which is not known yet,
    /// so the next place the server tells replaces this one.
    func noteTaken(_ time: Double, isFinished: Bool, of bookID: String) {
        Self.lock.withLock {
            var all = places()
            all[bookID] = KnownPlace(time: time, updatedAt: all[bookID]?.updatedAt ?? 0, isFinished: isFinished)
            try? write(all, to: placesURL)
        }
    }

    func stops() -> [String: HeardStop] { read([String: HeardStop].self, at: stopsURL) ?? [:] }

    func noteStop(_ stop: HeardStop, in bookID: String) {
        Self.lock.withLock {
            var all = stops()
            all[bookID] = stop
            try? write(all, to: stopsURL)
        }
    }
    private var stopsURL: URL { folder.appending(path: "stops.json", directoryHint: .notDirectory) }

    /// The library, the downloads and the player all write the places down.
    private static let lock = NSLock()

    /// How far the server's clock is ahead of this device's, in milliseconds, as last seen.
    var clockAhead: Double { read(Double.self, at: clockURL) ?? 0 }
    func noteClock(ahead: Double) { try? write(ahead, to: clockURL) }
    var knowsClock: Bool { read(Double.self, at: clockURL) != nil }
    func onServersClock(_ time: Double) -> Double { time + clockAhead }
    private var clockURL: URL { folder.appending(path: "clock.json", directoryHint: .notDirectory) }

    /// When the server last took something, or had nothing to take.
    var lastSynced: Date? { read(Date.self, at: syncedURL) }
    func noteSynced(_ date: Date) { try? write(date, to: syncedURL) }
    private var syncedURL: URL { folder.appending(path: "synced.json", directoryHint: .notDirectory) }

    private var placesURL: URL { folder.appending(path: "places.json", directoryHint: .notDirectory) }

    private func url(of id: String) -> URL {
        folder.appending(path: DownloadStore.safe(id) + ".json", directoryHint: .notDirectory)
    }

    private func places() -> [String: KnownPlace] { read([String: KnownPlace].self, at: placesURL) ?? [:] }

    private func read<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}

extension KnownPlace {
    init(_ progress: MediaProgress) {
        self.init(time: progress.currentTime, updatedAt: progress.lastUpdate ?? 0, isFinished: progress.isFinished,
                  isHidden: progress.hideFromContinueListening, finishedAt: progress.finishedAt)
    }
}

extension DownloadStore {
    /// The places the server just reported to one person, by book: where a downloaded book starts
    /// with no connection. Called after every library load.
    public func noteServerPlaces(_ places: [String: MediaProgress], for owner: String) {
        listening(of: owner).note(places.mapValues(KnownPlace.init))
    }

    /// The last place known here for a book: what it starts at with no connection.
    public func place(of bookID: String) -> MediaProgress? {
        listening.lastPlace(of: bookID).map {
            MediaProgress(libraryItemId: bookID, currentTime: $0.time, duration: nil, isFinished: $0.isFinished, lastUpdate: $0.updatedAt,
                          finishedAt: $0.finishedAt)
        }
    }

    /// All of them, read once.
    public func places() -> [String: MediaProgress] { listening.lastPlaces().mapValues(MediaProgress.init) }

    /// The books whose listening the server won't take. It stays on this device.
    public var refusedBooks: [String] {
        Set(listening.records().filter(\.isRefused).map(\.session.displayTitle)).sorted()
    }

    /// The listening of whoever is signed in.
    var listening: ListeningStore { listening(of: owner ?? "") }

    func listening(of owner: String) -> ListeningStore {
        ListeningStore(folder: root.appending(path: Self.listeningFolder, directoryHint: .isDirectory)
            .appending(path: Self.safe(owner), directoryHint: .isDirectory))
    }

    /// The dot keeps it apart from the book folders: `safe` never leaves one in a book's id.
    static let listeningFolder = ".listening"
}

extension MediaProgress {
    init(_ place: KnownPlace) {
        self.init(libraryItemId: nil, currentTime: place.time, duration: nil, isFinished: place.isFinished, lastUpdate: place.updatedAt,
                  isHidden: place.isHidden)
    }
}
