import SwiftUI
import UnfoldKit
import WidgetKit

struct BookEntry: TimelineEntry {
    let date: Date
    /// Nil when the app has left nothing to read: before it was first opened, or before the first
    /// unlock after a restart.
    let content: WidgetContent?
    var cover: Cover?
    /// The covers of the books up next, by their ids.
    var nextCovers: [String: CGImage] = [:]
    /// The color picked in the app. Nil when none was.
    var color: Shades?
}

/// The cover and its colour, read once for a whole timeline.
struct Cover {
    let image: CGImage
    let tint: Color

    /// Nil when the data is no picture. A big one is never held whole: a widget has 30 MB in all.
    init?(_ data: Data) {
        guard let image = CoverTint.picture(data, pixels: 480), let tint = CoverTint(cover: data) else { return nil }
        self.image = image
        self.tint = tint.color
    }
}

/// Reads what the app last wrote, and answers at once: it waits for nothing, and there is an answer
/// whatever is or isn't in the folder. A widget whose provider doesn't answer stays grey.
struct BookProvider: TimelineProvider {
    var folder = WidgetFolder.shared()

    /// What the system shows until the first answer, and if there never is one: a line that can be
    /// read, not grey bars.
    func placeholder(in context: Context) -> BookEntry { BookEntry(date: .now, content: nil) }

    func getSnapshot(in context: Context, completion: @escaping (BookEntry) -> Void) {
        completion(snapshot(isPreview: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BookEntry>) -> Void) {
        completion(timeline(from: .now))
    }

    func snapshot(isPreview: Bool) -> BookEntry {
        let content = folder?.read()
        guard isPreview, content?.book == nil else {
            return BookEntry(date: .now, content: content, cover: cover(for: content), nextCovers: nextCovers(for: content), color: folder?.color())
        }
        return BookEntry(date: .now, content: .book(Self.sample), color: folder?.color())
    }

    /// The app reloads the widgets when anything changes. They also look again by themselves, in case
    /// that word never came.
    func timeline(from now: Date) -> Timeline<BookEntry> {
        guard let content = folder?.read() else {
            return Timeline(entries: [BookEntry(date: now, content: nil)], policy: .after(now + WidgetContent.retry))
        }
        let cover = cover(for: content), next = nextCovers(for: content), color = folder?.color()
        return Timeline(entries: content.entries(from: now).map { BookEntry(date: $0.date, content: $0.content, cover: cover, nextCovers: next, color: color) },
                        policy: .after(now + WidgetContent.recheck))
    }

    private func cover(for content: WidgetContent?) -> Cover? {
        content?.book.flatMap { folder?.cover(for: $0.id) }.flatMap(Cover.init)
    }

    /// Small ones: their places are, and a widget has little memory.
    private func nextCovers(for content: WidgetContent?) -> [String: CGImage] {
        (content?.book?.next ?? []).reduce(into: [:]) { covers, book in
            covers[book.id] = folder?.cover(for: book.id).flatMap { CoverTint.picture($0, pixels: 160) }
        }
    }

    /// For the widget gallery, before a book was started.
    private static let sample = WidgetBook(id: "", title: "The Long Road North", author: "A. R. Hale", place: 30_420,
                                           duration: 66_120, speed: 1, isPlaying: false, written: .now,
                                           next: [WidgetNext(id: "1", title: "The Pass in Winter", author: "A. R. Hale"),
                                                  WidgetNext(id: "2", title: "Northbound", author: "A. R. Hale"),
                                                  WidgetNext(id: "3", title: "Field Notes", author: "June Okafor")])
}
