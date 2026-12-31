import Foundation
import Observation

/// The server's record of the listening, for Profile: loads it and keeps the last good one when a refresh fails.
@MainActor
@Observable
public final class StatsModel {
    /// What the server said last.
    public private(set) var stats: ListeningStats?
    public private(set) var error: ABSError?
    /// When it answered last.
    public private(set) var loadedAt: Date?

    private let api: any StatsAPI
    let timeZone: TimeZone
    let now: @Sendable () -> Date

    public init(api: any StatsAPI, timeZone: TimeZone = .current, now: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        self.timeZone = timeZone
        self.now = now
    }

    /// For the page coming on screen, from another tab: the server reads all
    /// the listening there is for each answer, so a recent one is kept.
    public func open() async {
        if let loadedAt, now().timeIntervalSince(loadedAt) < Self.oldAfter { return }
        await load()
    }
    private static let oldAfter: TimeInterval = 600

    public func load() async {
        do {
            stats = try await api.listeningStats()
            loadedAt = now()
            error = nil
        } catch is CancellationError {
            // The screen went away: nothing to say.
        } catch {
            self.error = error as? ABSError ?? .server(0)
        }
    }
}
