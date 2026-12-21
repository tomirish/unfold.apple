import Foundation

/// Playback that prefers the phone's own copy of a book. With a connection the server still gets
/// a normal session, so progress syncs as usual and only the audio comes from the phone. With
/// none, a downloaded book plays from a local session that is kept on the phone and sent later.
public actor OfflinePlayback: PlaybackAPI {
    public static let localPrefix = "play_local_"

    private let remote: any PlaybackAPI
    private let local: any LocalSessionAPI
    private let store: DownloadStore
    private let now: @Sendable () -> Date

    public init(remote: any PlaybackAPI, local: any LocalSessionAPI, store: DownloadStore,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.remote = remote
        self.local = local
        self.store = store
        self.now = now
    }

    public func openSession(for bookID: String, device: DeviceInfo) async throws -> PlaybackSession {
        do {
            return try await remote.openSession(for: bookID, device: device)
        } catch ABSError.offline {
            guard let book = store.book(bookID) else { throw ABSError.offline }
            let start = store.position(of: bookID) ?? 0
            let session = LocalSession(libraryItemId: book.id, displayTitle: book.title, displayAuthor: book.author,
                                       duration: book.duration, startTime: start, now: now(), device: device)
            var pending = store.pendingSessions()
            pending.append(session)
            try store.savePending(pending)
            return PlaybackSession(id: session.id, libraryItemId: book.id, displayTitle: book.title,
                                   displayAuthor: book.author, currentTime: start, duration: book.duration,
                                   audioTracks: book.files.map(\.track), chapters: book.chapters)
        }
    }

    public func sync(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        store.setPosition(currentTime, of: session.libraryItemId)
        if session.id.hasPrefix(Self.localPrefix) {
            try record(session.id, currentTime: currentTime, timeListened: timeListened)
        } else {
            try await remote.sync(session, currentTime: currentTime, timeListened: timeListened)
        }
    }

    public func close(_ session: PlaybackSession, currentTime: Double, timeListened: Double) async throws {
        store.setPosition(currentTime, of: session.libraryItemId)
        if session.id.hasPrefix(Self.localPrefix) {
            try record(session.id, currentTime: currentTime, timeListened: timeListened)
        } else {
            try await remote.close(session, currentTime: currentTime, timeListened: timeListened)
        }
    }

    /// The phone's file when the book is downloaded, the server's stream otherwise.
    public nonisolated func trackURL(session: PlaybackSession, track: AudioTrack) -> URL {
        if let book = store.book(session.libraryItemId),
           let file = book.files.first(where: { $0.track.index == track.index }) {
            return store.fileURL(for: book.id, name: file.name)
        }
        return remote.trackURL(session: session, track: track)
    }

    /// Sends the listening done offline, oldest first. What the server refuses or can't take now
    /// stays for next time; a session with no listening in it is dropped.
    @discardableResult
    public func sendPending() async -> Int {
        var sent = 0
        var left: [LocalSession] = []
        for session in store.pendingSessions() {
            guard session.timeListening > 0 else { continue }
            do {
                try await local.sendLocal(session)
                sent += 1
            } catch {
                left.append(session)
            }
        }
        try? store.savePending(left)
        return sent
    }

    public func pendingCount() -> Int { store.pendingSessions().count }

    private func record(_ id: String, currentTime: Double, timeListened: Double) throws {
        var pending = store.pendingSessions()
        guard let at = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[at].currentTime = currentTime
        pending[at].timeListening += timeListened
        pending[at].updatedAt = now().timeIntervalSince1970 * 1000
        try store.savePending(pending)
    }
}

/// Where listening done offline goes once there is a connection.
public protocol LocalSessionAPI: Sendable {
    func sendLocal(_ session: LocalSession) async throws
}

extension ABSClient: LocalSessionAPI {}
