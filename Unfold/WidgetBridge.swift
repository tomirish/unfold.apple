import UIKit
import UnfoldKit
import WidgetKit

/// Keeps the widgets in step: follows the app, and writes what they show when it changes.
@MainActor
final class WidgetBridge {
    /// The app's own. Nil when it was signed without the App Group.
    static let shared = WidgetFolder.shared().map { WidgetBridge(app: .shared, folder: $0) }

    private let app: AppModel
    private let folder: WidgetFolder
    private let reload: @MainActor () -> Void
    private let now: @MainActor () -> Date
    private var last: WidgetContent?
    private var following: Task<Void, Never>?
    /// The last play asked for from a widget that didn't work.
    private var failed: (bookID: String, reason: String)?

    init(app: AppModel, folder: WidgetFolder, now: @escaping @MainActor () -> Date = { Date() },
         reload: @escaping @MainActor () -> Void = { WidgetCenter.shared.reloadAllTimelines() }) {
        self.app = app
        self.folder = folder
        self.now = now
        self.reload = reload
        last = folder.read()
    }

    /// Writes every change from here on: play, pause, another book, its end, signing in and out.
    func follow() {
        guard following == nil else { return }
        following = Task { [weak self] in
            for await _ in Observations({ [weak self] in self?.content }) {
                guard let self else { return }
                update()
            }
        }
    }

    /// Plays a book for a widget's button, and has the widgets' file ready before it returns: the
    /// system draws them again then.
    func play(_ bookID: String) async {
        await app.start()
        guard let player = app.player else { return }
        failed = nil
        await player.play(bookID)
        if !player.isPlaying, let reason = player.failure { failed = (bookID, reason) }
        update()
    }

    func pause() async {
        await app.start()
        await app.player?.pause()
        update()
    }

    /// Writes the file and reloads the widgets if there is news, or `always`.
    func update(always: Bool = false) {
        if app.player?.isPlaying == true { failed = nil }
        guard let content, always || content.isNews(after: last) else { return }
        do {
            try folder.write(content)
        } catch {
            return
        }
        last = content
        reload()
        fetchCover(for: content)
    }

    /// Nil while it isn't known yet, which leaves the widgets as they are.
    private var content: WidgetContent? {
        if app.isSigningOut { return .signedOut }
        guard let player = app.player, let library = app.library else { return app.isStarting ? nil : .signedOut }
        if let session = player.session {
            return .book(WidgetBook(id: session.libraryItemId, title: session.displayTitle ?? "", author: session.displayAuthor ?? "",
                                    place: player.elapsed, duration: player.duration, speed: player.speed,
                                    isPlaying: player.isPlaying, written: now(), failure: reason(for: session.libraryItemId, player.failure)))
        }
        if let book = library.continueListening.first {
            return .book(WidgetBook(id: book.id, title: book.title, author: book.author,
                                    place: library.progress[book.id]?.currentTime ?? 0, duration: book.duration,
                                    speed: BookSpeeds().speed(for: book.id), isPlaying: false, written: now(), failure: reason(for: book.id)))
        }
        // The library hasn't answered, or not at all with no connection: the book stays as last written.
        if library.current == nil || library.isLoading || library.error != nil, var book = (last ?? folder.read())?.book,
           player.finished?.libraryItemId != book.id {
            book.isPlaying = false
            book.written = now()
            book.failure = reason(for: book.id)
            return .book(book)
        }
        return .nothingStarted
    }

    private func reason(for bookID: String, _ failure: String? = nil) -> String? {
        (failure ?? failed.flatMap { $0.bookID == bookID ? $0.reason : nil }).map(WidgetBook.short)
    }

    /// The cover, if the folder misses it. One that can't be fetched now is asked for with the next change.
    private func fetchCover(for content: WidgetContent) {
        guard let client = app.client, let id = content.book?.id, folder.cover(for: id) == nil else { return }
        Task {
            guard let cover = await CoverStore.shared.image(for: id, pixels: 600, client: client, saved: app.downloadStore) else { return }
            try? folder.writeCover(Self.small(cover), for: id)
            reload()
        }
    }

    /// The middle of the cover, square, no larger than its largest place: a widget has little memory.
    static func small(_ cover: UIImage) -> Data {
        let side = min(480, max(1, min(cover.size.width, cover.size.height)))
        let scale = side / max(1, min(cover.size.width, cover.size.height))
        let size = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).jpegData(withCompressionQuality: 0.8) { _ in
            cover.draw(in: CGRect(origin: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), size: size))
        }
    }
}

/// What the widgets' buttons do, here in the app.
enum WidgetActions {
    static func play(_ bookID: String) async { await WidgetBridge.shared?.play(bookID) }
    static func pause() async { await WidgetBridge.shared?.pause() }
}
