import Foundation

/// The server side of listening: open a session, report progress, close it.
public protocol PlaybackAPI: Sendable {
    func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession
    func sync(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws
    func close(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws
    /// Closes without a place, which leaves the server's own alone.
    func close(_ session: PlaybackSession) async throws
    func trackURL(session: PlaybackSession, track: AudioTrack) -> URL
}

/// Where listening goes when it was not reported as it happened, and where the server's own place
/// is read back.
public protocol LocalSessionAPI: Sendable {
    func sendLocal(_ session: LocalSession) async throws
    /// The server's place in a book, or nil when it has none.
    func place(of bookID: String) async throws -> MediaProgress?
    /// `date` is when that was, in milliseconds since 1970. Without one it is now.
    func markFinished(_ bookID: String, at date: Double?) async throws
    /// Takes the mark off again. The server then puts the book at its beginning.
    func markUnfinished(_ bookID: String) async throws
}

extension ABSClient: PlaybackAPI {
    public func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession {
        let data = try await post("api/items/\(bookID)/play", json: PlayRequest(deviceInfo: device))
        return try decode(PlaybackSession.self, data)
    }

    public func sync(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        _ = try await post("api/session/\(session.id)/sync",
                           json: SyncBody(currentTime: currentTime, timeListened: timeListened, duration: session.duration))
    }

    public func close(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        _ = try await post("api/session/\(session.id)/close",
                           json: SyncBody(currentTime: currentTime, timeListened: timeListened, duration: session.duration))
    }

    public func close(_ session: PlaybackSession) async throws {
        _ = try await send("POST", "api/session/\(session.id)/close")
    }

    /// The public session route: it carries no token, so none ends up in a URL, a log or AirPlay.
    public func trackURL(session: PlaybackSession, track: AudioTrack) -> URL {
        server.endpoint("public/session/\(session.id)/track/\(track.index)")
    }
}

extension ABSClient: LocalSessionAPI {
    /// The server keeps whichever place is newer by the time it was heard. It answers 200 either way.
    public func sendLocal(_ session: LocalSession) async throws {
        _ = try await post("api/session/local", json: session)
    }

    public func place(of bookID: String) async throws -> MediaProgress? {
        try await book(bookID).progress
    }

    /// Only the flag: a place sent with it can turn the book back to unfinished.
    public func markFinished(_ bookID: String, at date: Double?) async throws {
        _ = try await send("PATCH", "api/me/progress/\(bookID)", body: FinishBody(isFinished: true, finishedAt: date))
    }

    /// Only the flag here too: the server throws away a place that comes with it.
    public func markUnfinished(_ bookID: String) async throws {
        _ = try await send("PATCH", "api/me/progress/\(bookID)", body: ["isFinished": false])
    }
}

/// Keeps every play on this device until the server has it, and prefers the device's own copy of
/// a book.
///
/// The server takes any place sent on an open session, even one older than what another device
/// just reported. So a place goes there only as it is heard. Anything older goes to
/// /api/session/local with the time it was heard, where the server keeps the newer one.
///
/// A play that began or went on without the server's place being read is not checked. It sends
/// nothing until the place has been read, and then the server's may win: `ListeningRecord.decisive`.
///
/// A downloaded book the server doesn't answer for plays from here, and stays a local play until it
/// stops: a session opened partway could overwrite another device's place.
public actor OfflinePlayback {
    /// A play going on: from its opening until its close has been tried.
    private struct Play {
        var session: PlaybackSession
        /// The session's id, and those it had before a server restart.
        var sessionIDs: Set<String>
        let device: DeviceInfo
        let isLocal: Bool
        var record: ListeningRecord
        /// The server's clock has been compared with this device's during this play.
        var knowsClock = false
        var isReadingClock = false
        /// What was heard went to /api/session/local and no answer came, so the server may have it. Until
        /// it answers, everything goes there again: it knows the record and counts it once. The open session
        /// would count it once more.
        var isLocalUnanswered = false
    }

    /// Another device moved the book. The player goes there and says so with `land`.
    public struct Move: Sendable {
        /// Where to play on: the server's place.
        public let place: Double
        let server: KnownPlace
    }

    /// What reading the server's place means for a play.
    private enum Finding {
        case clear, moved(Move)
        /// Another device heard the book to its end. This one plays on where it is, and sends nothing
        /// until it has heard enough to count as listening again: until then the book stays finished.
        case finishedElsewhere
    }

    /// What came of asking the server where a book has got to.
    public enum PlaceCheck: Sendable {
        case nothingNew, moved(Move), unanswered
    }

    private let remote: any PlaybackAPI
    private let local: any LocalSessionAPI
    private let store: DownloadStore
    private let owner: String?
    private let listening: ListeningStore
    private let patience: any Patience
    private let now: @Sendable () -> Date
    private var plays: [String: Play] = [:]
    private var running: [String: Task<Void, Never>] = [:]
    private var closings: [String: Task<Void, Never>] = [:]
    /// The records begun since Unfold opened whose sending has not failed. They are on their way, and don't
    /// count as waiting.
    private var untried: Set<String> = []
    /// How many rounds of sending the sign may show.
    private var rounds = 0
    /// The last call that sends listening got no answer from the server.
    private var isAway = false
    /// One element when what `report` tells may have changed.
    nonisolated let changes: AsyncStream<Void>
    private let changed: AsyncStream<Void>.Continuation

    /// `patience` is how long a book on this device waits for the server before it plays anyway.
    public init(remote: any PlaybackAPI, local: any LocalSessionAPI, store: DownloadStore,
                patience: Duration = .seconds(3), now: @escaping @Sendable () -> Date = Date.init) {
        self.init(remote: remote, local: local, store: store, patience: TimedPatience(limit: patience), now: now)
    }

    init(remote: any PlaybackAPI, local: any LocalSessionAPI, store: DownloadStore, patience: any Patience,
         now: @escaping @Sendable () -> Date) {
        self.remote = remote
        self.local = local
        self.store = store
        self.owner = store.owner
        self.listening = store.listening
        self.patience = patience
        self.now = now
        (changes, changed) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    deinit { changed.finish() }

    // MARK: Opening

    /// Opens a play of a book at the newest place known, once what this device still holds for it
    /// has been sent.
    public func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession {
        let play: Play
        if let saved = store.book(bookID) {
            do {
                play = try await patience.wait { try await self.openOnServer(bookID, device: device) }
            } catch let error where Self.playsAnyway(after: error) {
                play = openHere(saved, device: device)
            }
        } else {
            play = try await openOnServer(bookID, device: device)
        }
        // Playing it again is no longer calling it finished.
        dropFinishMark(of: bookID)
        plays[play.record.id] = play
        untried.insert(play.record.id)
        return play.session
    }

    /// Why a book can't be opened now, asked without touching any play. Nil when it can, as far as anyone
    /// knows, and for a book on this device.
    func refusal(of bookID: String) async -> ABSError? {
        guard store.book(bookID) == nil else { return nil }
        do {
            _ = try await local.place(of: bookID)
            return nil
        } catch let error as ABSError where [.offline, .signedOut, .server(403), .server(404)].contains(error) {
            return error
        } catch {
            return nil
        }
    }

    /// Another play of the book has taken over from this one. Until then this one keeps the place: the
    /// new one may still fail to open.
    public func release(_ session: PlaybackSession) {
        guard let id = id(of: session) else { return }
        plays[id] = nil
        nowWaits(id)
    }

    private func openOnServer(_ bookID: String, device: DeviceInfo) async throws -> Play {
        _ = try? await patience.wait { try await self.sendBeforeOpening(bookID) }
        try Task.checkCancellation()
        guard isOwners else { throw ABSError.signedOut }
        let local = self.local
        async let answer = try? patience.wait { try await local.place(of: bookID) }
        let opened = try await remote.openSession(for: bookID, device: device)
        let progress = await answer ?? nil
        if let progress { listening.note([bookID: KnownPlace(progress)]) }
        var start = opened.currentTime
        var base = progress.map(KnownPlace.init) ?? KnownPlace(time: start, updatedAt: 0, isFinished: false)
        // Still here only if it could not be sent. It is the newer place if nobody has moved the
        // book since, or if the server's stamp says so; with no stamp read, it is not. A server that
        // opens the book at its beginning has no other place to lose, so far as it said.
        let held = listening.held(of: bookID)
        var unchecked = held == nil ? nil : 0.0
        let hasNoOther = progress == nil && opened.currentTime == 0
        if let held, hasNoOther || !held.isBehind(MediaProgress(base)) || (progress != nil && heardAt(held) > base.updatedAt) {
            start = held.place.start(in: opened.duration)
            base = KnownPlace(time: start, updatedAt: 0, isFinished: false)
            unchecked = heardUnchecked(before: held)
        }
        var record = ListeningRecord(session: LocalSession(
            libraryItemId: bookID, displayTitle: opened.displayTitle ?? "", displayAuthor: opened.displayAuthor ?? "",
            duration: opened.duration, startTime: start, now: now(), device: device))
        record.base = base
        record.unchecked = unchecked
        record.follow(held)
        return Play(session: opened.starting(at: start), sessionIDs: [opened.id], device: device, isLocal: false, record: record)
    }

    private func openHere(_ book: DownloadedBook, device: DeviceInfo) -> Play {
        let place = listening.lastPlace(of: book.id)
        let start = place?.start(in: book.duration) ?? 0
        var record = ListeningRecord(session: LocalSession(
            libraryItemId: book.id, displayTitle: book.title, displayAuthor: book.author,
            duration: book.duration, startTime: start, now: now(), device: device))
        let told = listening.serverPlace(of: book.id)
        record.base = place == told ? told : place.map { KnownPlace(time: $0.time, updatedAt: 0, isFinished: false) }
        let held = listening.held(of: book.id)
        record.unchecked = place == told ? 0 : heardUnchecked(before: held)
        record.follow(held)
        let session = PlaybackSession(id: record.id, libraryItemId: book.id, displayTitle: book.title,
                                      displayAuthor: book.author, currentTime: start, duration: book.duration,
                                      audioTracks: book.files.map(\.track), chapters: book.chapters, extras: book.extras ?? [])
        return Play(session: session, sessionIDs: [session.id], device: device, isLocal: true, record: record)
    }

    /// What was heard without the server just before a play begins: short sittings add up. After a
    /// long pause the count starts again.
    private func heardUnchecked(before last: ListeningRecord?) -> Double {
        guard let last, Self.milliseconds(now()) - last.session.updatedAt <= 60_000 else { return 0 }
        return last.unchecked ?? last.unsent
    }

    /// Everything but a clear no from the server, or a tap taken back.
    private static func playsAnyway(after error: any Error) -> Bool {
        switch error {
        case ABSError.server(403), ABSError.server(404): false
        default: !(error is CancellationError)
        }
    }

    /// Lets go of a play that lost to a later tap, before anything was heard.
    public func discard(_ session: PlaybackSession) {
        guard let id = id(of: session), let play = plays.removeValue(forKey: id) else { return }
        nowWaits(id)
        guard !play.isLocal else { return }
        let remote = self.remote
        Task { try? await remote.close(play.session) }
    }

    /// Where each track plays from: the device's file when the book is downloaded, the server's
    /// stream otherwise.
    public nonisolated func trackURLs(of session: PlaybackSession) -> [URL] {
        let book = store.book(session.libraryItemId)
        return session.audioTracks.map { track in
            if let book, let file = book.files.first(where: { $0.track.index == track.index }) {
                return store.fileURL(for: book.id, name: file.name)
            }
            return remote.trackURL(session: session, track: track)
        }
    }

    /// Whether this device knows of any place in a book. Opening a play asked the server.
    nonisolated func hasBeenStarted(_ bookID: String) -> Bool {
        listening.lastPlace(of: bookID).map { $0.time > 0 || $0.isFinished } ?? false
    }

    /// Where this device last heard a book, whenever that was.
    nonisolated func lastStop(in bookID: String) -> HeardStop? { listening.stops()[bookID] }

    /// Whether every track of a play is a file on this device. A book replaced on the server since the
    /// play began, or since the download, has other tracks, and a place in one is not one in the other.
    nonisolated func hasFiles(of session: PlaybackSession) -> Bool {
        guard let book = store.book(session.libraryItemId), book.files.count == session.audioTracks.count else { return false }
        return session.audioTracks.allSatisfy { track in
            book.files.contains { $0.track.index == track.index && abs($0.track.duration - track.duration) < 0.1 }
        }
    }

    // MARK: Listening

    /// Writes down where a play is and the seconds heard since the last time. Never waits for the
    /// network. This is the only count of seconds the server is missing.
    public func record(_ session: PlaybackSession, at time: Double, heard: Double, reachedEnd: Bool = false, wentBackTo: Double? = nil) {
        guard let id = id(of: session) else { return }
        // A place only chosen is where to go on, not where the sound stopped.
        if heard > 0 { listening.noteStop(HeardStop(place: time, at: now(), wentBackTo: wentBackTo), in: session.libraryItemId) }
        change(id) {
            $0.session.currentTime = time
            $0.session.timeListening += heard
            $0.session.updatedAt = Self.milliseconds(now())
            $0.unsent += heard
            if let seconds = $0.unchecked { $0.unchecked = seconds + heard }
            $0.isPlaceUnsent = true
            $0.reachedEnd = reachedEnd
        }
    }

    /// Sends what is written down for a play, once the server's place is known. Throws when it did
    /// not get through; it is then still here. Answers with a move when another device has got
    /// somewhere else, having sent nothing.
    @discardableResult
    public func sync(_ session: PlaybackSession) async throws -> Move? {
        guard let id = id(of: session) else { return nil }
        return try await alone(session.libraryItemId) { try await self.syncNow(id) }
    }

    /// The session of a play now: a new one when the server had lost the old.
    public func current(_ session: PlaybackSession) -> PlaybackSession {
        id(of: session).flatMap { plays[$0]?.session } ?? session
    }

    private func syncNow(_ id: String) async throws -> Move? {
        if plays[id]?.record.unchecked != nil {
            switch try await checkNow(id) {
            case .clear: break
            case .moved(let move): return move
            case .finishedElsewhere: return nil
            }
        }
        guard let play = plays[id], play.record.hasNews else { return nil }
        guard !play.isLocal, !play.isLocalUnanswered, play.record.isPlaceUnsent, isFresh(play.record) else {
            try await sendLocal(id)
            return nil
        }
        guard isOwners else { throw ABSError.signedOut }
        do {
            try await report(play.record, on: play.session)
        } catch ABSError.server(404) {
            // A restarted server has forgotten its sessions.
            let new = try await remote.openSession(for: play.record.bookID, device: play.device)
            plays[id]?.session = new
            plays[id]?.sessionIDs.insert(new.id)
            guard let record = plays[id]?.record else { return nil }
            try await report(record, on: new)
        }
        return nil
    }

    private func report(_ record: ListeningRecord, on session: PlaybackSession) async throws {
        noteSent(record, stamp: listening.knowsClock ? listening.onServersClock(Self.milliseconds(now())) : nil)
        try await remote.sync(session, currentTime: record.session.currentTime, timeListened: record.unsent)
        let sentAt = Self.milliseconds(now())
        taken(record, locally: false)
        guard let play = plays[record.id], !play.knowsClock, !play.isReadingClock else { return }
        plays[record.id]?.isReadingClock = true
        // A task of its own: an answer that comes later than anyone waits still tells it.
        try? await patience.wait { await Task { await self.readClock(record, sentAt: sentAt) }.value }
    }

    /// Once for each play: the stamp the server gave the place just sent tells how the clocks differ.
    /// With no answer, or another place in it by now, the next place sent tries again.
    private func readClock(_ record: ListeningRecord, sentAt: Double) async {
        let progress = try? await local.place(of: record.bookID)
        plays[record.id]?.isReadingClock = false
        guard isOwners, let progress, progress.currentTime == record.session.currentTime, let stamp = progress.lastUpdate else { return }
        plays[record.id]?.knowsClock = true
        listening.noteClock(ahead: stamp - sentAt)
    }

    /// Before a place goes out. A record of a play that is over never gets another place, so only a
    /// play going on has to remember; it is on disk with the next place written down.
    private func noteSent(_ record: ListeningRecord, stamp: Double?) {
        plays[record.id]?.record.noteSent(record.session.currentTime, stamp: stamp)
    }

    /// Whether this device holds something of a play that the server is missing.
    public func holdsNews(of session: PlaybackSession) -> Bool {
        id(of: session).flatMap { plays[$0]?.record.hasNews } ?? false
    }

    // MARK: Where another device got to

    /// Asks where the server has got to, before a play goes on after a long pause. When it doesn't
    /// answer in time the play counts as not checked, and asks again before it sends anything.
    public func check(_ session: PlaybackSession) async -> PlaceCheck {
        guard let id = id(of: session) else { return .nothingNew }
        do {
            let found = try await patience.wait { try await self.alone(session.libraryItemId) { try await self.checkNow(id) } }
            if case .moved(let move) = found { return .moved(move) }
            return .nothingNew
        } catch {
            doubt(session)
            return .unanswered
        }
    }

    /// Whether the server has got somewhere else, once it has what this device held from before.
    private func checkNow(_ id: String) async throws -> Finding {
        guard let play = plays[id] else { return .clear }
        let bookID = play.record.bookID
        let began = Self.milliseconds(now())
        let isFresh = isFresh(play.record)
        try await sendHeld(of: bookID, except: id)
        if !isFresh { try await sendLocal(id) }
        let progress = try await read(bookID)
        guard let record = plays[id]?.record else { return .clear }
        // The answer may have taken a while, with somebody listening: a place is written down every 15 seconds.
        let isHeardHere = record.session.updatedAt >= began - 20_000 && record.unchecked ?? 0 >= ListeningRecord.decisive
        if let progress, record.isBehind(progress), !isHeardHere {
            let server = KnownPlace(progress)
            guard server.isAtEnd(of: record.session.duration) else { return .moved(Move(place: server.time, server: server)) }
            change(id) { $0.unchecked = $0.unchecked ?? 0 }
            return .finishedElsewhere
        }
        change(id) {
            if let progress { $0.base = KnownPlace(progress) }
            $0.unchecked = nil
        }
        return .clear
    }

    /// The player has gone where another device had got to. What was heard here still counts as
    /// listening.
    public func land(_ session: PlaybackSession, _ move: Move) {
        guard let id = id(of: session) else { return }
        change(id) {
            $0.base = move.server
            $0.session.currentTime = move.place
            $0.isPlaceUnsent = false
            $0.unchecked = nil
            $0.forgetSent()
        }
    }

    /// A play goes on without the server's place being known. What it held until now is a play of
    /// its own, judged by when it was heard.
    public func doubt(_ session: PlaybackSession) {
        guard let id = id(of: session), closings[id] == nil, var play = plays[id] else { return }
        if play.record.hasNews {
            let old = play.record
            var next = ListeningRecord(session: LocalSession(
                libraryItemId: old.bookID, displayTitle: old.session.displayTitle, displayAuthor: old.session.displayAuthor,
                duration: old.session.duration, startTime: old.session.currentTime, now: now(), device: play.device))
            next.base = old.isPlaceUnsent ? KnownPlace(time: old.session.currentTime, updatedAt: 0, isFinished: false) : old.base
            next.follow(old)
            play.record = next
            play.isLocalUnanswered = false
            plays[id] = nil
            untried.insert(next.id)
        }
        play.record.unchecked = 0
        plays[play.record.id] = play
    }

    private func read(_ bookID: String) async throws -> MediaProgress? {
        guard isOwners else { throw ABSError.signedOut }
        let progress = try await local.place(of: bookID)
        if let progress { listening.note([bookID: KnownPlace(progress)]) }
        return progress
    }

    // MARK: Closing

    /// Ends a play. What was written down goes to the server from here; nobody has to wait for it.
    public func close(_ session: PlaybackSession) {
        guard let id = id(of: session), closings[id] == nil, let play = plays[id] else { return }
        let isFresh = isFresh(play.record)
        closings[id] = Task {
            try? await self.alone(session.libraryItemId) { try await self.closeNow(id, isFresh: isFresh) }
            self.closings[id] = nil
            self.plays[id] = nil
            self.nowWaits(id)
        }
        changed.yield()
    }

    /// Waits until every play that ended has been closed on the server, or could not be.
    public func closed() async {
        for closing in closings.values { await closing.value }
    }

    private func closeNow(_ id: String, isFresh: Bool) async throws {
        guard isOwners, let play = plays[id] else { return }
        if play.record.unchecked != nil { try await sendHeld(of: play.record.bookID, except: id) }
        if play.isLocal {
            try await sendLocal(id)
        } else if play.record.isPlaceUnsent, isFresh, play.record.unchecked == nil, !play.isLocalUnanswered {
            do {
                try await remote.close(play.session, currentTime: play.record.session.currentTime,
                                       timeListened: play.record.unsent)
            } catch ABSError.server {
                try await sendLocal(id)
                return
            }
            if play.record.reachedEnd { try await finish(play.record, try await read(play.record.bookID)) }
            taken(play.record, locally: false)
        } else {
            if play.record.hasNews { _ = try? await sendLocal(id) }
            try await remote.close(play.session)
        }
    }

    // MARK: Marked as finished, and not after all

    /// The newest place known here for a book, or nil when it was never begun.
    nonisolated func lastPlace(of bookID: String) -> KnownPlace? { listening.lastPlace(of: bookID) }

    /// Where a book was that is marked as finished here only: the server has it there still.
    nonisolated func placeUnderMark(of bookID: String) -> Double? { listening.finishMark(of: bookID)?.session.currentTime }

    /// The listener calls a book finished, whose play has just ended at `place` or which is not playing at
    /// all. `date` is for one that was finished before: when that was.
    func finish(_ book: MarkedBook, at place: Double, on date: Double? = nil, device: DeviceInfo) {
        // Taken off a moment ago, and perhaps not on the server yet.
        for record in listening.records() where record.bookID == book.id && record.mark == false {
            change(record.id) {
                $0.mark = nil
                $0.isPlaceUnsent = false
            }
        }
        hold(mark: true, book, at: place, on: date, device: device)
        listening.noteTaken(place, isFinished: true, of: book.id)
    }

    /// Not finished after all: the book is where it was, and with no `place` as if never begun. The server is
    /// told both, one after the other, also when it never heard of the mark: its answer to that may have got lost.
    func unfinish(_ book: MarkedBook, at place: Double?, device: DeviceInfo) {
        dropFinishMark(of: book.id)
        hold(mark: false, book, at: place, device: device)
    }

    /// Sends what is held of one book, once its last play is closed.
    func deliver(_ bookID: String) async {
        await closed()
        rounds += 1
        defer { rounds -= 1 }
        await send(listening.records().filter { $0.bookID == bookID })
        nothingGotThrough(for: bookID)
    }

    private func hold(mark: Bool, _ book: MarkedBook, at place: Double?, on date: Double? = nil, device: DeviceInfo) {
        let bookID = book.id
        var record = ListeningRecord(session: LocalSession(
            libraryItemId: bookID, displayTitle: book.title, displayAuthor: book.author,
            duration: book.duration, startTime: place ?? 0, now: now(), device: device))
        // After what was heard before it, also within the same moment: the oldest is sent first.
        let last = listening.records().filter { $0.bookID == bookID }.map(\.session.updatedAt).max() ?? 0
        record.session.updatedAt = max(record.session.updatedAt, last + 1)
        record.mark = mark
        record.finishedAt = date
        record.isPlaceUnsent = !mark
        record.base = place.map { KnownPlace(time: $0, updatedAt: 0, isFinished: true) }
        untried.insert(record.id)
        try? listening.save(record)
    }

    private func dropFinishMark(of bookID: String) {
        if let mark = listening.finishMark(of: bookID) { change(mark.id) { $0.mark = nil } }
    }

    private func sendMark(_ isFinished: Bool, _ record: ListeningRecord) async throws {
        let bookID = record.bookID
        if isFinished {
            // What was heard before it has gone already, the oldest first: a place after the mark
            // would take it off again.
            try await local.markFinished(bookID, at: record.finishedAt)
            listening.noteSynced(now())
            // The place read before may have been the one without the mark.
            if listening.record(record.id)?.mark == true { listening.noteTaken(record.session.currentTime, isFinished: true, of: bookID) }
            change(record.id) { $0.mark = nil }
            return
        }
        let wasBegun = record.base != nil
        var there = try await read(bookID)
        if let marked = there, marked.isFinished {
            // The mark left the place as it was, and another device may have got further than was known here.
            // The beginning may be what an undo cut short has left there: that is no place to go to.
            if marked.currentTime > 0, !wasBegun || record.session.currentTime > 0 {
                change(record.id) { $0.session.currentTime = marked.currentTime }
            }
            try await local.markUnfinished(bookID)
            there = try await read(bookID)
        }
        guard let held = listening.record(record.id), held.mark == false else { return }
        let place = there?.currentTime ?? 0
        // It is where it belongs. A book meant to be at its beginning, and begun elsewhere by now, stays there.
        let isThere = held.session.currentTime == 0 || abs(place - held.session.currentTime) <= 0.01
        if isThere {
            listening.noteTaken(place, isFinished: false, of: bookID)
            listening.noteSynced(now())
        }
        change(record.id) {
            $0.mark = nil
            if isThere { $0.isPlaceUnsent = false }
            // The beginning is where the server puts a book that is no longer finished: nobody went there.
            if let there, there.currentTime == 0 { $0.base = KnownPlace(there) }
        }
    }

    // MARK: Sending what the server is missing

    /// Sends what the server is missing. Called when Unfold opens and comes to the front. What the
    /// server keeps refusing goes once a day, or when its book is played.
    ///
    /// `isRetry` for the round every few minutes: nobody sees it, and it leaves out what the server said no
    /// to even once. Three of those, a few minutes apart, would put a book off for a day.
    @discardableResult
    public func sendPending(isRetry: Bool = false) async -> Int {
        let time = Self.milliseconds(now())
        let waiting = Set(listening.records().filter { !$0.mayBeSent(at: time) || (isRetry && $0.refusals ?? 0 > 0) }.map(\.bookID))
        if !isRetry { rounds += 1 }
        defer { if !isRetry { rounds -= 1 } }
        return await send(listening.records().filter { !waiting.contains($0.bookID) })
    }

    /// Oldest first: each play went on from where the one before it ended.
    @discardableResult
    private func send(_ records: [ListeningRecord]) async -> Int {
        changed.yield()
        defer { changed.yield() }
        var sent = 0
        var held: Set<String> = []
        for record in records.reversed() where !held.contains(record.bookID) {
            do {
                if try await alone(record.bookID, { try await self.sendLocal(record.id) }) { sent += 1 }
            } catch ABSError.offline {
                break
            } catch ABSError.server(let status) where Self.refusing.contains(status) {
                change(record.id) {
                    $0.refusals = ($0.refusals ?? 0) + 1
                    $0.refusedAt = Self.milliseconds(now())
                }
                held.insert(record.bookID)
            } catch {
                held.insert(record.bookID)
            }
        }
        return sent
    }

    /// The answers that are a no to what was sent, and not a server in trouble.
    private static let refusing: Set<Int> = [400, 403, 404, 500]

    private func sendBeforeOpening(_ bookID: String) async throws {
        await closed()
        try await alone(bookID) { try await self.sendHeld(of: bookID) }
    }

    /// Sends what is held for one book. Throws when the server didn't answer; what it refuses stays
    /// and stands in nobody's way.
    private func sendHeld(of bookID: String, except id: String? = nil) async throws {
        // A play that is closing may have been called finished meanwhile, and that comes after it.
        let began = id.flatMap { plays[$0]?.record.session.startedAt } ?? .infinity
        for record in listening.records().reversed()
        where record.bookID == bookID && record.id != id && (record.mark == nil || record.session.startedAt < began) {
            do {
                try await sendLocal(record.id)
            } catch ABSError.server {
                untried.remove(record.id)
                return
            }
        }
    }

    /// Sends one record with the time it was heard, and reads the place back: the server answers
    /// 200 whether or not it took the place. Its own stamps decide wherever they can. If nobody has
    /// moved the book since this device knew it, the record is stamped after the server's last
    /// change, whatever this device's clock says.
    @discardableResult
    private func sendLocal(_ id: String) async throws -> Bool {
        guard isOwners else { throw ABSError.signedOut }
        guard let held = plays[id]?.record ?? listening.record(id), held.hasNews else { return false }
        if let mark = held.mark {
            try await sendMark(mark, held)
            if mark || listening.record(id) == nil { return true }
        }
        // A play going on here has the server's stamp already, from the last time.
        let known = plays[id].flatMap {
            $0.isLocal && isFresh($0.record) && $0.record.unchecked == nil && closings[id] == nil ? $0.record.base : nil
        }.flatMap { $0.updatedAt > 0 ? $0 : nil }
        let before: MediaProgress? = if let known { MediaProgress(known) } else { try await read(held.bookID) }
        guard let record = plays[id]?.record ?? listening.record(id), record.hasNews else { return false }
        var sending = record.session
        sending.updatedAt = heardAt(record)
        if let before, let last = before.lastUpdate {
            let isBehind = record.isBehind(before)
            if !record.isPlaceUnsent || (isBehind && record.unchecked.map { $0 < ListeningRecord.decisive } ?? false) {
                // Only the listening counts, not the place.
                sending.updatedAt = min(sending.updatedAt, last - 1)
            } else if !isBehind || isFresh(record) {
                sending.updatedAt = max(sending.updatedAt, last + 1)
            }
        }
        guard isOwners else { throw ABSError.signedOut }
        noteSent(record, stamp: sending.updatedAt)
        // A no says nothing about an earlier try that got no answer.
        let wasUnanswered = plays[id]?.isLocalUnanswered ?? false
        plays[id]?.isLocalUnanswered = true
        do {
            try await local.sendLocal(sending)
        } catch ABSError.server(let status) where Self.refusing.contains(status) {
            plays[id]?.isLocalUnanswered = wasUnanswered
            throw ABSError.server(status)
        }
        if known != nil {
            taken(record, locally: true, stamp: sending.updatedAt)
            return true
        }
        let after = try await read(record.bookID)
        let isOurs = after.map { abs($0.currentTime - record.session.currentTime) <= 1 } ?? false
        if !isOurs, let last = before?.lastUpdate, sending.updatedAt > last, after?.lastUpdate == last {
            throw ABSError.server(200)
        }
        if record.reachedEnd { try await finish(record, after) }
        taken(record, locally: true, stamp: isOurs ? after?.lastUpdate : nil, isOurs: isOurs)
        return true
    }

    /// When a record was heard, by the server's clock as far as it is known, and never in the future.
    private func heardAt(_ record: ListeningRecord) -> Double {
        listening.onServersClock(min(record.session.updatedAt, Self.milliseconds(now())))
    }

    /// The server has `sent`. More may have been heard meanwhile, so only what was sent comes off
    /// the record.
    private func taken(_ sent: ListeningRecord, locally: Bool, stamp: Double? = nil, isOurs: Bool = true) {
        let time = sent.session.currentTime
        plays[sent.id]?.isLocalUnanswered = false
        if plays[sent.id] != nil { untried.insert(sent.id) }
        listening.noteSynced(now())
        change(sent.id) {
            $0.refusals = nil
            $0.unsent = max(0, $0.unsent - sent.unsent)
            if !locally { $0.session.timeListening = max(0, $0.session.timeListening - sent.unsent) }
            if $0.place == sent.place { $0.isPlaceUnsent = false }
            if isOurs {
                let sending = SentPlace(place: time, stamp: stamp ?? $0.sentPlaces?.last { $0.place == time }?.stamp)
                $0.base = KnownPlace(time: time, updatedAt: stamp ?? $0.base?.updatedAt ?? 0, isFinished: sent.reachedEnd, sent: sending)
            }
            $0.noteAnswered(time)
        }
        guard isOurs else { return }
        listening.noteTaken(time, isFinished: sent.reachedEnd, of: sent.bookID)
        // To what was heard here after it, this place is not another device's.
        for later in plays.values.map(\.record) + listening.records() where later.bookID == sent.bookID && later.session.updatedAt > sent.session.updatedAt {
            change(later.id) { $0.base = KnownPlace(time: time, updatedAt: stamp ?? 0, isFinished: sent.reachedEnd) }
        }
    }

    /// The server never calls a book finished by itself when it had no place for it.
    private func finish(_ sent: ListeningRecord, _ progress: MediaProgress?) async throws {
        guard let progress, !progress.isFinished, sent.session.duration > 0, sent.session.duration - progress.currentTime <= KnownPlace.nearEnd else { return }
        try await local.markFinished(sent.bookID, at: nil)
    }

    // MARK: What the server is missing, told

    /// What is not on the server yet, and whether it is being sent. The book playing goes out every 15
    /// seconds and is left out until that fails, or the sign on the Library would come and go.
    func report() -> SyncReport {
        let records = listening.records()
        let refused = Set(records.filter(\.isRefused).map(\.bookID))
        func books(_ isIn: (ListeningRecord) -> Bool) -> [UnsentBook] {
            var books: [UnsentBook] = []
            for record in records where isIn(record) {
                if let i = books.firstIndex(where: { $0.id == record.bookID }) {
                    books[i].seconds += record.unsent
                } else {
                    books.append(UnsentBook(id: record.bookID, title: record.session.displayTitle, seconds: record.unsent))
                }
            }
            return books
        }
        let isSending = records.contains {
            closings[$0.id] != nil
                || (rounds > 0 && !refused.contains($0.bookID) && (plays[$0.id] == nil || !untried.contains($0.id)))
        }
        return SyncReport(waiting: books { !refused.contains($0.bookID) && !untried.contains($0.id) },
                          refused: books { refused.contains($0.bookID) }, isSending: isSending, isAway: isAway,
                          lastSynced: listening.lastSynced)
    }

    /// The server just told every place: with nothing waiting here, both have the same.
    public func heardFromServer() {
        guard listening.records().isEmpty else { return }
        listening.noteSynced(now())
        changed.yield()
    }

    /// A call for this book failed, or was the last one: what is left of it waits from here on.
    private func nothingGotThrough(for bookID: String) {
        for record in listening.records() where record.bookID == bookID { untried.remove(record.id) }
        changed.yield()
    }

    /// The play is over: what the server has not got of it waits.
    private func nowWaits(_ id: String) {
        untried.remove(id)
        changed.yield()
    }

    // MARK: Helpers

    /// Another person may sign in while a call is out: their account must never get this listening.
    private var isOwners: Bool { store.owner == owner }

    private func id(of session: PlaybackSession) -> String? {
        plays.first { $0.value.sessionIDs.contains(session.id) }?.key
    }

    /// Heard just now, not written down a while ago.
    private func isFresh(_ record: ListeningRecord) -> Bool {
        Self.milliseconds(now()) - record.session.updatedAt < 5000
    }

    /// Changes one record, the one in use if its play is going on, else a fresh read of the disk.
    private func change(_ id: String, _ edit: (inout ListeningRecord) -> Void) {
        guard var record = plays[id]?.record ?? listening.record(id) else { return }
        edit(&record)
        plays[id]?.record = record
        try? listening.save(record)
    }

    /// No answer, or one from what stands before the server.
    private static func isAway(after error: any Error) -> Bool {
        switch error {
        case ABSError.offline, ABSError.server(502...504): true
        default: false
        }
    }

    /// One call at a time for each book, so no second is sent twice and no place overtakes another.
    /// A call that has started
    /// runs on even if whoever asked stops waiting.
    private func alone<T: Sendable>(_ bookID: String, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        while let other = running[bookID] { await other.value }
        let task = Task {
            do {
                let answer = try await work()
                self.isAway = false
                self.changed.yield()
                return answer
            } catch {
                self.isAway = Self.isAway(after: error)
                self.nothingGotThrough(for: bookID)
                throw error
            }
        }
        running[bookID] = Task {
            _ = await task.result
            self.running[bookID] = nil
        }
        return try await task.value
    }

    private static func milliseconds(_ date: Date) -> Double { date.timeIntervalSince1970 * 1000 }
}

/// How long an answer of the server is waited for. A test decides it without a clock.
protocol Patience: Sendable {
    /// Runs `work`, but may stop waiting for it and say there is no connection.
    func wait<T: Sendable>(for work: @escaping @Sendable () async throws -> T) async throws -> T
}

struct TimedPatience: Patience {
    let limit: Duration

    func wait<T: Sendable>(for work: @escaping @Sendable () async throws -> T) async throws -> T {
        let (answers, answer) = AsyncThrowingStream<T, any Error>.makeStream()
        let working = Task {
            do {
                answer.yield(try await work())
            } catch {
                answer.finish(throwing: error)
            }
        }
        let limit = self.limit
        let timer = Task {
            try await Task.sleep(for: limit)
            answer.finish(throwing: ABSError.offline)
        }
        defer {
            working.cancel()
            timer.cancel()
        }
        for try await value in answers { return value }
        throw CancellationError()
    }
}

extension PlaybackSession {
    func starting(at time: Double) -> PlaybackSession {
        PlaybackSession(id: id, libraryItemId: libraryItemId, displayTitle: displayTitle, displayAuthor: displayAuthor,
                        currentTime: time, duration: duration, audioTracks: audioTracks, chapters: chapters, extras: extras)
    }
}
