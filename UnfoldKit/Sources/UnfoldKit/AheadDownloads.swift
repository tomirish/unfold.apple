import Foundation
import Observation

/// How many of the books up next come to the device by themselves, besides the one being heard.
public enum DownloadsAhead: Int, CaseIterable, Sendable {
    case off = 0, one = 1, two = 2, three = 3, five = 5, all = 1000

    public var title: String {
        switch self {
        case .off: "Off"
        case .one: "Next Book"
        case .all: "All"
        default: "Next \(rawValue)"
        }
    }
}

/// Keeps the book being heard and those up next on the device, and takes finished ones off it.
///
/// It counts the books ahead of the one playing and tops them up: `check()` is called whenever
/// something may have changed, and does nothing when all is well. The transfers are handed to the
/// system in reading order, as many as fit, because one begun while Unfold is in the background may
/// have to wait for Wi-Fi and power. The one that plays first is asked for first. The person's own downloads are never stopped or held up.
@MainActor
@Observable
public final class AheadDownloads {
    /// Fewer stops what has not begun to arrive; what is here stays. Off stops all that is on its way.
    public var ahead: DownloadsAhead {
        didSet {
            defaults.set(ahead.rawValue, forKey: Self.aheadKey)
            check()
        }
    }
    /// Whether these downloads may use mobile data. Low Data Mode is respected either way.
    public var usesMobileData: Bool {
        didSet {
            guard usesMobileData != oldValue else { return }
            defaults.set(usesMobileData, forKey: Self.mobileKey)
            mustRestart = true
            check()
        }
    }
    /// Whether a book finished on this device leaves it. Those finished before this was turned on stay,
    /// and so do those finished on another one.
    public var removesFinished: Bool {
        didSet {
            guard removesFinished != oldValue else { return }
            defaults.set(removesFinished, forKey: Self.removeKey)
            // Nobody asked for the finished ones here now to go when they were finished.
            if removesFinished { saved.finishedHere = [] }
            check()
        }
    }
    /// The books that are to come and are not on their way yet, for want of room, a connection or the
    /// right to download, or behind those that are.
    public private(set) var waiting: [UpNextBook] = []
    /// The next book waits until there is room for it.
    public private(set) var needsRoom = false
    /// The server doesn't let this account download.
    public private(set) var isNotAllowed = false

    /// Why books wait, in words for the screen, when it is more than a slow connection.
    public var waitingReason: String? {
        if isNotAllowed { return "Your server doesn't let this account download. An admin can allow it." }
        return needsRoom ? "There is no room for the next book: 5 GB always stay free." : nil
    }

    /// Room that is always left: enough for photos and a system update, which the system asks for in
    /// gigabytes, on the smallest phones too.
    static let roomToLeave: Int64 = 5_000_000_000
    /// How much of a book has to be behind the listener before its series comes down: the five
    /// minutes that also make a place count, or half of a short book.
    static let begun = ListeningRecord.decisive
    /// The system slows down with thousands of transfers waiting. One book may have more.
    static let mostFiles = 100
    static let aheadKey = "downloadsAhead", mobileKey = "downloadsAheadOnMobileData", removeKey = "removesFinishedDownloads"

    private let upNext: UpNextModel
    private let library: LibraryModel
    private let downloads: DownloadsModel
    private let store: DownloadStore
    private let client: ABSClient
    private let defaults: UserDefaults
    private let room: @MainActor () -> Int64?
    private let owner: String?
    private let file: URL
    /// The book marked as finished that can still be undone, set by the app. Its download stays until then.
    @ObservationIgnored public var undoable: (() -> String?)?
    @ObservationIgnored private var saved: Saved
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var isStopped = false
    @ObservationIgnored private var countedFor: String?
    @ObservationIgnored private var first: String?
    /// The transfers under way were asked for with the old setting for mobile data.
    @ObservationIgnored private var mustRestart = false

    private struct Saved: Codable {
        /// Downloads begun here and not by the listener.
        var mine: Set<String> = []
        /// Taken back by the listener: these don't come again by themselves, until asked for or until
        /// their series is started again.
        var refused: Set<String> = []
        /// The series heard last, and the number got to in it.
        var series: String?
        var number: Double?
        /// Books heard to their end on this device since they came.
        var finishedHere: Set<String> = []
    }

    /// `room` is the space the system would make for something the person wants, in bytes.
    public init(upNext: UpNextModel, library: LibraryModel, downloads: DownloadsModel, store: DownloadStore, client: ABSClient,
                defaults: UserDefaults = .standard, room: (@MainActor () -> Int64?)? = nil) {
        self.upNext = upNext
        self.library = library
        self.downloads = downloads
        self.store = store
        self.client = client
        self.defaults = defaults
        self.room = room ?? { store.room }
        owner = store.owner
        ahead = (defaults.object(forKey: Self.aheadKey) as? Int).flatMap(DownloadsAhead.init) ?? .two
        usesMobileData = defaults.bool(forKey: Self.mobileKey)
        removesFinished = defaults.object(forKey: Self.removeKey) as? Bool ?? true
        file = store.root.appending(path: "ahead.json", directoryHint: .notDirectory)
        saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        downloads.network = { [weak self] in self?.network(for: $0) ?? .any }
        downloads.onAsked = { [weak self] in self?.asked($0) }
        downloads.onTakenBack = { [weak self] in self?.takenBack($0) }
        downloads.onSettled = { [weak self] in self?.check() }
    }

    /// Looks whether something should come or go. Call it when a book starts, moves on or ends, when
    /// Up Next changes, when Unfold comes to the front and when the connection is back.
    public func check() {
        guard !isStopped else { return }
        again = true
        guard running == nil else { return }
        running = Task {
            while again, !isStopped {
                again = false
                await pass()
            }
            running = nil
        }
    }

    /// Call it with each place heard. It notes a book that ends here, and looks once, when the book has
    /// begun to count.
    public func heard(_ place: MediaProgress) {
        if let id = place.libraryItemId, place.isFinished != saved.finishedHere.contains(id) {
            if place.isFinished { saved.finishedHere.insert(id) } else { saved.finishedHere.remove(id) }
            save()
        }
        guard let id = upNext.current, id != countedFor, isBegun else { return }
        countedFor = id
        check()
    }

    /// For signing out: nothing begins from here on.
    public func stop() { isStopped = true }

    func settled() async { await running?.value }

    private func pass() async {
        if removesFinished { removeFinished() }
        noteSeries()
        await letGo()
        if mustRestart {
            mustRestart = false
            for id in saved.mine where isComing(id) { await downloads.restart(id) }
        }
        await topUp()
        let next = wanted.first { isComing($0.id) && !downloads.isPaused($0.id) }?.id
        if next != first {
            first = next
            await downloads.setFirst(next)
        }
        waiting = isBegun ? wanted.filter { downloads.state(of: $0.id) == .none && !saved.refused.contains($0.id) } : []
        save()
    }

    /// Coming back to a series after another one, or going back in it, starts it again: what was
    /// taken back there may come once more.
    private func noteSeries() {
        guard isBegun, let here = upNext.seriesPlace else { return }
        if let series = saved.series, series != here.id || here.number ?? 0 < saved.number ?? 0 { saved.refused.subtract(here.books) }
        saved.series = here.id
        saved.number = here.number
    }

    // MARK: What comes

    /// The book being heard, unless it is over, and as many after it as asked for.
    private var wanted: [UpNextBook] {
        guard ahead != .off else { return [] }
        let now = upNext.currentBook.flatMap { isOver($0.id) ? nil : $0 }
        return (now.map { [$0] } ?? []) + upNext.books.filter { $0.id != now?.id }.prefix(ahead.rawValue)
    }

    private func isOver(_ id: String) -> Bool { (library.progress[id] ?? library.placeHere?(id))?.isFinished == true }

    private func isComing(_ id: String) -> Bool {
        if case .downloading = downloads.state(of: id) { true } else { false }
    }

    /// A book tried for a minute or two changes nothing: neither does its series come, nor does the
    /// one before it stop.
    private var isBegun: Bool {
        guard let id = upNext.current, let place = library.progress[id] ?? library.placeHere?(id) else { return false }
        let length = library.books.first { $0.id == id }?.duration ?? place.duration ?? .infinity
        return place.isFinished || place.currentTime >= min(Self.begun, length / 2)
    }

    /// Stops what came down by itself and is over or no longer up next, or lies beyond the number asked
    /// for and has not begun to arrive.
    private func letGo() async {
        let listed = Set(upNext.books.map(\.id)), wanted = Set(wanted.map(\.id))
        for id in saved.mine where !wanted.contains(id) {
            let mayGo = ahead == .off || (isBegun && id != upNext.current)
            switch downloads.state(of: id) {
            case .downloading(let part):
                if listed.contains(id) ? ahead == .off || part == 0 : mayGo || isOver(id) { await drop(id) }
            case .failed:
                if mayGo { await drop(id) }
            case .none, .downloaded:
                saved.mine.remove(id)
            }
        }
    }

    private func drop(_ id: String) async {
        saved.mine.remove(id)
        await downloads.discard(id)
    }

    private func topUp() async {
        needsRoom = false
        guard isBegun else { return }
        var isAllowed: Bool?
        for book in wanted where downloads.state(of: book.id) == .none && !saved.refused.contains(book.id) {
            let coming = downloads.coming
            guard coming.isEmpty || coming.reduce(0, { $0 + $1.files.count }) < Self.mostFiles else { return }
            let size = Self.size(book.size, duration: book.duration)
            if let room = room(), room - downloads.stillToCome - size < Self.roomToLeave {
                needsRoom = true
                return
            }
            do {
                if isAllowed == nil {
                    let answer = try await client.mayDownload()
                    isAllowed = answer
                    isNotAllowed = !answer
                }
                guard isAllowed == true else { return }
                let full = try await client.book(book.id)
                // Meanwhile the list, the settings or the account may have changed.
                guard !isStopped, store.owner == owner, isBegun, wanted.contains(where: { $0.id == book.id }),
                      downloads.state(of: book.id) == .none, !saved.refused.contains(book.id) else { continue }
                saved.mine.insert(book.id)
                saved.finishedHere.remove(book.id)
                save()
                await downloads.begin(full, client: client)
            } catch ABSError.server {
                // This book can't come; the next one may.
            } catch {
                return
            }
        }
    }

    /// Bytes, by the usual quality of audiobooks where the server names no size.
    static func size(_ size: Int64, duration: Double) -> Int64 { size > 0 ? size : Int64(min(duration * 16_000, Bounded<Double>.most)) }

    private func network(for id: String) -> DownloadNetwork {
        guard saved.mine.contains(id) else { return .any }
        return usesMobileData ? .notLowData : .notMobile
    }

    // MARK: What the listener does

    /// Downloads a book themselves, whatever was decided about it before. A finished one stays.
    private func asked(_ id: String) {
        saved.mine.remove(id)
        saved.refused.remove(id)
        saved.finishedHere.remove(id)
        save()
    }

    /// The listener stops a book that is still waiting.
    public func skip(_ id: String) { takenBack(id) }

    private func takenBack(_ id: String) {
        saved.mine.remove(id)
        saved.refused.insert(id)
        save()
        check()
    }

    // MARK: What goes

    /// Takes off what was finished here, once the server has that too, so nothing heard depends on this
    /// device. Not the book in the player, nor one that is up next or can still be undone.
    private func removeFinished() {
        let done = downloads.downloaded.map(\.id).filter(saved.finishedHere.contains)
        guard !done.isEmpty else { return }
        let places = store.listening.serverPlaces()
        let unsent = Set(store.listening.records().filter(\.hasNews).map(\.bookID))
        let listed = Set(upNext.books.map(\.id))
        for id in done where places[id]?.isFinished == true && !unsent.contains(id) && !listed.contains(id) && id != upNext.loaded && id != undoable?() {
            saved.mine.remove(id)
            saved.finishedHere.remove(id)
            downloads.takeOff(id)
        }
    }

    private func save() {
        // The folder may be someone else's by now.
        guard !isStopped, store.owner == owner else { return }
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: file, options: .atomic)
    }
}

extension DownloadStore {
    /// The room for something the person wants, which counts what the system would clear for it.
    public var room: Int64? {
        #if os(tvOS)
        (try? root.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
        #else
        (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        #endif
    }
}

extension ABSClient {
    private struct Rights: Decodable {
        struct Permissions: Decodable { let download: Bool? }
        let permissions: Permissions?
    }

    /// Whether an admin lets this account download.
    func mayDownload() async throws -> Bool {
        try decode(Rights.self, try await get("api/me")).permissions?.download ?? true
    }
}
