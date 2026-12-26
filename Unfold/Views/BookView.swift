import SwiftUI
import UnfoldKit

/// What a book's page shows: the book, or why it isn't there. With neither, it is loading.
@MainActor
@Observable
final class BookPage {
    private(set) var book: Book?
    private(set) var failure: ABSError?
    private var wasCancelled = false

    func load(_ bookID: String, from client: ABSClient, library: LibraryModel?) async {
        if wasCancelled {
            wasCancelled = false
            failure = nil
        }
        library?.recall(bookID)
        do {
            let found = try await client.book(bookID)
            library?.recall(bookID, told: found.progress)
            book = found
            failure = nil
        } catch is CancellationError {
            // Mostly the page went away, and it loads again when it comes back. If it is still here, it
            // must not spin for good.
            guard book == nil else { return }
            wasCancelled = true
            failure = .offline
        } catch {
            failure = error as? ABSError ?? .server(0)
        }
    }
}

struct BookView: View {
    let bookID: String
    let player: Player
    let client: ABSClient
    let openPlayer: () -> Void
    @Environment(AppModel.self) private var app
    @State private var page = BookPage()
    @State private var asksToFinish = false

    /// The library hears of every place as it is reached, so the page keeps up while a book plays.
    private var place: MediaProgress? { app.library?.progress[bookID] }

    var body: some View {
        ScrollView {
            if let book = page.book {
                details(title: book.title, author: book.author, byline: byline(book), length: book.duration, progress: place,
                        summary: book.summary) {
                    DownloadControl(book: book, downloads: app.downloads, client: client)
                }
            } else if page.failure != nil, let saved = app.downloads.downloaded.first(where: { $0.id == bookID }) {
                details(title: saved.title, author: saved.author, byline: saved.author, length: saved.duration, progress: place, summary: "") {
                    Label("Downloaded", systemImage: "arrow.down.circle.fill").font(.footnote).foregroundStyle(.secondary)
                }
            } else if let failure = page.failure {
                ContentUnavailableView {
                    Label("Can't Load This Book", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failure.message)
                } actions: {
                    Button("Try Again") { Task { await load() } }
                }
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .inlineTitle()
        .task { await load() }
    }

    private func load() async { await page.load(bookID, from: client, library: app.library) }

    private func details(title: String, author: String, byline: String, length: Double, progress: MediaProgress?, summary: String,
                         @ViewBuilder download: () -> some View) -> some View {
        VStack(spacing: 10) {
            CoverView(bookID: bookID, client: client, size: 260)
                .shadow(radius: 12, y: 8)
                .padding(.bottom, 8)
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            SeriesLine(bookID: bookID).multilineTextAlignment(.center)
            Text(byline).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text(DurationText.lengthAndLeft(duration: length, progress: progress, speed: app.library?.speed(of: bookID) ?? 1)).font(.subheadline).foregroundStyle(.secondary)
            Button {
                Task {
                    await player.play(bookID)
                    if player.session?.libraryItemId == bookID { openPlayer() }
                }
            } label: {
                Text(actionTitle(progress)).onAccent().frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 8)
            Text(startsAt(progress)).font(.footnote).foregroundStyle(.secondary)
            download()
            if let upNext = app.upNext { UpNextButton(bookID: bookID, upNext: upNext) }
            FinishButton(bookID: bookID, asksToFinish: $asksToFinish,
                         book: MarkedBook(id: bookID, title: title, author: author, duration: length))
                .font(.subheadline)
                .finishQuestion(isPresented: $asksToFinish) { await app.finish?.markFinished() }
            if let failure = player.failure(of: bookID) {
                Text(failure).font(.footnote).foregroundStyle(.red)
            }
            if !summary.isEmpty {
                Text(summary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
            }
        }
        .padding()
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    private func byline(_ book: Book) -> String {
        book.narrator.isEmpty ? book.author : "\(book.author) · Read by \(book.narrator)"
    }

    private func actionTitle(_ progress: MediaProgress?) -> String {
        if player.session?.libraryItemId == bookID, player.isPlaying { return "Now Playing" }
        guard let progress else { return "Play" }
        return progress.isFinished ? "Listen Again" : progress.currentTime > 0 ? "Resume" : "Play"
    }

    private func startsAt(_ progress: MediaProgress?) -> String {
        guard let progress, !progress.isFinished, progress.currentTime > 0 else { return "Starts at the beginning" }
        return "Starts at \(DurationText.clock(progress.currentTime))"
    }
}

extension EnvironmentValues {
    /// Shows a series. Nil where there is no page for one.
    @Entry var openSeries: (@MainActor (Shelf.ID) -> Void)?
}

/// Under a book's title: its series and its number there. A tap shows the series. Nothing for a book in
/// none, and the first for a book in several.
struct SeriesLine: View {
    let bookID: String
    @Environment(AppModel.self) private var app
    @Environment(\.openSeries) private var openSeries

    var body: some View {
        if let openSeries, let place = app.browse?.series(of: bookID).first, let name = place.series {
            Button { openSeries(Shelf.id(.series, name)) } label: {
                // The arrow is part of the line, and never stands alone on the next.
                Text("\(name)\(place.number.map { " · Book\u{a0}\($0)" } ?? "")\u{a0}\(Image(systemName: "chevron.forward"))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    // A finger gets more than the line, and the line no more room for it.
                    .padding(.vertical, 12)
                    .contentShape(.rect)
                    .padding(.vertical, -12)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(name)\(place.number.map { ", Book \($0)" } ?? "")")
            .accessibilityHint("Shows the series")
        }
    }
}

/// Download, follow, cancel or remove one book.
struct DownloadControl: View {
    let book: Book
    let downloads: DownloadsModel
    let client: ABSClient
    @State private var confirmRemove = false

    var body: some View {
        Group {
            switch downloads.state(of: book.id) {
            case .none:
                Button("Download", systemImage: "arrow.down.circle") { Task { await downloads.download(book, client: client) } }
            case .downloading(let fraction):
                HStack {
                    ProgressView(value: fraction).accessibilityLabel("Downloading")
                    Button("Cancel Download", systemImage: "xmark.circle") { Task { await downloads.cancel(book.id) } }
                        .labelStyle(.iconOnly)
                }
            case .downloaded:
                Button("Remove Download", systemImage: "trash") { confirmRemove = true }
                    .confirmationDialog("Remove the download?", isPresented: $confirmRemove) {
                        Button("Remove Download", role: .destructive) { downloads.delete(book.id) }
                    } message: {
                        Text("The book stays in your library to stream or download again.")
                    }
            case .failed(let reason):
                VStack(spacing: 4) {
                    Text(reason).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack(spacing: 20) {
                        Button("Try Again", systemImage: "arrow.clockwise") { Task { await downloads.download(book, client: client) } }
                        Button("Cancel Download", systemImage: "xmark.circle") { Task { await downloads.cancel(book.id) } }
                            .labelStyle(.iconOnly)
                    }
                }
            }
        }
        .font(.subheadline)
        .padding(.top, 4)
        .sensoryFeedback(trigger: downloads.state(of: book.id)) { _, now in
            switch now {
            case .downloaded: .success
            case .failed: .error
            default: nil
            }
        }
    }
}

#if DEBUG
#Preview("Book") {
    let client = PreviewData.client()
    NavigationStack {
        BookView(bookID: "b1", player: Player(api: client, engine: AVQueueAudioEngine(),
                                              device: DeviceInfo(deviceId: "preview", clientVersion: "0", model: "iPhone")),
                 client: client) {}
    }
    .environment(PreviewData.app())
}
#endif
