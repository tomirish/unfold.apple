import Foundation

/// The call behind Remove from Continue Listening, so tests can stand in for the server.
protocol ContinueListeningAPI: Sendable {
    func hideFromContinueListening(_ bookID: String) async throws
}

extension ABSClient: ContinueListeningAPI {
    func hideFromContinueListening(_ bookID: String) async throws {
        _ = try await send("PATCH", "api/me/progress/\(bookID)", body: ["hideFromContinueListening": true])
    }
}

extension LibraryModel {
    /// Takes a book off Continue Listening. Its place stays, and playing it again brings it back. The
    /// one in the player is closed first. Answers with what went wrong; the book is back then.
    public func removeFromContinueListening(_ bookID: String, player: Player, client: ABSClient) async -> ABSError? {
        await remove(bookID, player: player, api: client)
    }

    func remove(_ bookID: String, player: Player, api: any ContinueListeningAPI) async -> ABSError? {
        let index = continueListening.firstIndex { $0.id == bookID } ?? 0
        let isLoaded = player.session?.libraryItemId == bookID
        if isLoaded { _ = await player.leave() }
        hide(bookID)
        do {
            // A place that comes to the server after this would bring the book back.
            if isLoaded { await player.stop() }
            try await api.hideFromContinueListening(bookID)
            return nil
        } catch {
            unhide(bookID, at: index)
            return error as? ABSError ?? .server(0)
        }
    }
}
