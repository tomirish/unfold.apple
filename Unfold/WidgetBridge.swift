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
    private var followingColor: Task<Void, Never>?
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
        followingColor = Task { [weak self] in
            for await picked in Observations({ [weak self] in self?.app.appearance.picked }) {
                self?.updateColor(picked)
                // The color picker gives many a second while a finger moves.
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func updateColor(_ picked: Shades?) {
        guard folder.color() != picked, (try? folder.writeColor(picked)) != nil else { return }
        reload()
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
        fetchCovers(for: content)
    }

    /// Nil while it isn't known yet, which leaves the widgets as they are.
    private var content: WidgetContent? {
        if app.isSigningOut { return .signedOut }
        guard let player = app.player, let library = app.library else { return app.isStarting ? nil : .signedOut }
        if let session = player.session {
            return .book(WidgetBook(id: session.libraryItemId, title: session.displayTitle ?? "", author: session.displayAuthor ?? "",
                                    place: player.elapsed, duration: player.duration, speed: player.speed,
                                    isPlaying: player.isPlaying, written: now(), failure: reason(for: session.libraryItemId, player.failure(of: session.libraryItemId)),
                                    next: next(after: session.libraryItemId)))
        }
        if !library.couldNotLoad, let book = library.continueListening.first {
            return .book(WidgetBook(id: book.id, title: book.title, author: book.author,
                                    place: library.progress[book.id]?.currentTime ?? 0, duration: book.duration,
                                    speed: BookSpeeds().speed(for: book.id), isPlaying: false, written: now(), failure: reason(for: book.id),
                                    next: next(after: book.id)))
        }
        // The library hasn't answered, or not at all with no connection: the book stays as last written.
        if library.current == nil || library.isLoading || library.error != nil, var book = (last ?? folder.read())?.book,
           player.finished?.libraryItemId != book.id {
            book.isPlaying = false
            book.written = now()
            book.failure = reason(for: book.id)
            book.next = next(after: book.id)
            return .book(book)
        }
        return .nothingStarted
    }

    private func next(after bookID: String) -> [WidgetNext] {
        (app.upNext?.books ?? []).filter { $0.id != bookID }.prefix(WidgetNext.most).map { WidgetNext(id: $0.id, title: $0.title, author: $0.author) }
    }

    private func reason(for bookID: String, _ failure: String? = nil) -> String? {
        (failure ?? failed.flatMap { $0.bookID == bookID ? $0.reason : nil }).map(WidgetBook.short)
    }

    /// The covers the folder misses: the book's own first, then the next ones, each with one word to the
    /// widgets. One that can't be fetched now is asked for with the next change.
    private func fetchCovers(for content: WidgetContent) {
        guard let client = app.client else { return }
        let first = content.bookIDs.prefix(1), rest = content.bookIDs.dropFirst()
        for ids in [first, rest] {
            let missing = ids.filter { folder.cover(for: $0) == nil }
            guard !missing.isEmpty else { continue }
            Task {
                var isNew = false
                for id in missing {
                    guard let cover = await CoverStore.shared.image(for: id, pixels: 600, client: client, saved: app.downloadStore) else { continue }
                    try? folder.writeCover(Self.small(cover), for: id)
                    isNew = true
                }
                if isNew { reload() }
            }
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
