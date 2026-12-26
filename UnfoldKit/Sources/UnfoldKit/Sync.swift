import Foundation
import Observation

/// A book with listening, a place or a finish that the server hasn't got.
public struct UnsentBook: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    /// Seconds heard. None when only the place or the finish is still to go.
    public internal(set) var seconds: Double
}

/// What `OfflinePlayback` knows about the sending.
struct SyncReport: Sendable, Equatable {
    var waiting: [UnsentBook]
    /// The server won't take these. They stay on this device.
    var refused: [UnsentBook]
    var isSending: Bool
    var lastSynced: Date?
}

/// Whether the server has everything heard on this device: the sign on Home and its sheet.
@MainActor
@Observable
public final class SyncModel {
    public enum State: Sendable, CaseIterable {
        case allThere, sending, waiting, noServer, refused
    }

    /// Not on the server yet, the book heard last first.
    public private(set) var waiting: [UnsentBook] = []
    public private(set) var refused: [UnsentBook] = []
    public private(set) var lastSynced: Date?
    /// Try Again was tapped and is not through yet.
    public private(set) var isTrying = false
    /// Told when a retry got something through.
    @ObservationIgnored public var onSent: (() -> Void)?

    private var isSending = false
    private let playback: OfflinePlayback
    private let moment: Duration
    @ObservationIgnored private var showing: Task<Void, Never>?
    @ObservationIgnored private var secondsWaited = 0
    @ObservationIgnored private var retry: Task<Void, Never>?

    /// How long something waits before it is tried again by itself, in seconds.
    static let retryEvery = 180

    /// Sending shows only when it takes longer than a `moment`.
    public init(playback: OfflinePlayback, moment: Duration = .seconds(1)) {
        self.playback = playback
        self.moment = moment
        let changes = playback.changes
        Task { [weak self] in
            await self?.refresh()
            for await _ in changes { await self?.refresh() }
        }
    }

    /// Listening that waits is what is at stake, so it comes before a server that is away.
    public func state(isServerAway: Bool) -> State {
        if isSending { return .sending }
        if !waiting.isEmpty { return .waiting }
        if isServerAway { return .noServer }
        return refused.isEmpty ? .allThere : .refused
    }

    public var secondsWaiting: Double { waiting.reduce(0) { $0 + $1.seconds } }

    /// Call about once a second. Tries again every few minutes while something waits: the server may have
    /// been away with the network there all along.
    public func tick() {
        guard !waiting.isEmpty, retry == nil else { return }
        secondsWaited += 1
        guard secondsWaited >= Self.retryEvery else { return }
        secondsWaited = 0
        retry = Task {
            if await playback.sendPending(isRetry: true) > 0 { onSent?() }
            retry = nil
        }
    }

    /// The listener asks for it. Long enough to be seen, also when the answer comes at once.
    public func tryAgain() async {
        guard !isTrying else { return }
        isTrying = true
        async let least: Void? = try? Task.sleep(for: moment)
        await playback.sendPending()
        _ = await least
        isTrying = false
    }

    func refresh() async {
        let now = await playback.report()
        // Only what changed: the sign must not be drawn again each time a playing book is sent.
        if now.waiting != waiting { waiting = now.waiting }
        if now.refused != refused { refused = now.refused }
        if now.lastSynced != lastSynced { lastSynced = now.lastSynced }
        if waiting.isEmpty { secondsWaited = 0 }
        show(sending: now.isSending)
    }

    private func show(sending: Bool) {
        guard sending else {
            showing?.cancel()
            showing = nil
            if isSending { isSending = false }
            return
        }
        guard showing == nil else { return }
        showing = Task {
            try? await Task.sleep(for: moment)
            if !Task.isCancelled { isSending = true }
        }
    }

    /// Waits for the retry under way.
    func settled() async { await retry?.value }
}
