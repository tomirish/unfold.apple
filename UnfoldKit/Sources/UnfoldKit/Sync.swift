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
    var isAway: Bool
    var lastSynced: Date?
}

/// Whether the server has everything heard on this device: the sign on the Library, its sheet, and the account in Settings.
@MainActor
@Observable
public final class SyncModel {
    public enum State: Sendable, CaseIterable {
        case allThere, sending, waiting, noServer, refused
    }

    /// What the listener is told of it in a word. `waiting` is with the server there.
    public enum Sign: Sendable, CaseIterable {
        case allThere, syncing, offline, waiting, refused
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
    private var isAway = false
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

    /// Something can wait with the server there: it wants a new sign-in, or it answered that it is in trouble.
    public func sign(isServerAway: Bool, isSignInNeeded: Bool) -> Sign {
        switch state(isServerAway: isServerAway) {
        case .allThere: .allThere
        case .sending: .syncing
        case .waiting: !isSignInNeeded && (isAway || isServerAway) ? .offline : .waiting
        case .noServer: .offline
        case .refused: .refused
        }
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
        if now.isAway != isAway { isAway = now.isAway }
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

/// The sign as it is shown, without flicker: a short round or a passing gap shows nothing, and Syncing stays
/// long enough to be read.
public struct SteadySign: Sendable {
    public private(set) var shown: SyncModel.Sign
    private var shownSince = ContinuousClock.now
    private var wanted: SyncModel.Sign
    private var wantedSince = ContinuousClock.now

    public init(_ shown: SyncModel.Sign = .allThere) {
        self.shown = shown
        wanted = shown
    }

    /// Takes in how it is now. Answers how long until it wants to be asked again, or nil if nothing is to come.
    public mutating func follow(_ sign: SyncModel.Sign, at now: ContinuousClock.Instant = .now) -> Duration? {
        if sign != wanted {
            wanted = sign
            wantedSince = now
        }
        guard wanted != shown else { return nil }
        var due = wantedSince + delay
        if shown == .syncing { due = max(due, shownSince + .seconds(1)) }
        guard due <= now else { return now.duration(to: due) }
        shown = wanted
        shownSince = now
        return nil
    }

    private var delay: Duration {
        switch wanted {
        // `SyncModel` has waited a second already.
        case .syncing: .milliseconds(500)
        // A round that was seen to fail is no passing gap.
        case .offline, .waiting: shown == .syncing ? .zero : .seconds(3)
        case .allThere, .refused: .zero
        }
    }
}
