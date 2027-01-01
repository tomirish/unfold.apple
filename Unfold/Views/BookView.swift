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
    @Environment(\.openFile) private var openFile
    @Environment(\.dynamicTypeSize) private var type
    @State private var page = BookPage()
    @State private var asksToFinish = false

    /// The library hears of every place as it is reached, so the page keeps up while a book plays.
    private var place: MediaProgress? { app.library?.progress[bookID] }

    var body: some View {
        ScrollView {
            if let book = page.book {
                details(title: book.title, author: book.author, byline: byline(book), length: book.duration, progress: place,
                        summary: book.summary, kind: book.kind, extras: book.extras) {
                    DownloadControl(book: book, downloads: app.downloads, client: client)
                }
            } else if page.failure != nil, let saved = app.downloads.downloaded.first(where: { $0.id == bookID }) {
                details(title: saved.title, author: saved.author, byline: saved.author, length: saved.duration, progress: place, summary: "",
                        kind: saved.kind, extras: saved.extras ?? []) {
                    Label("Downloaded", systemImage: "arrow.down.circle.fill").font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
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

    private func load() async {
        await page.load(bookID, from: client, library: app.library)
        if let book = page.book, page.failure == nil { await app.downloads.heard(of: book, client: client) }
    }

    private func details(title: String, author: String, byline: String, length: Double, progress: MediaProgress?, summary: String, kind: BookKind,
                         extras: [BookFile], @ViewBuilder download: () -> some View) -> some View {
        // All there is of a book without audio. The first is the server's main one.
        let pdf = kind == .pdf ? extras.first(where: \.isPDF) : nil, beside = extras.filter { $0 != pdf }
        let cover = CoverView(bookID: bookID, client: client, size: Self.cover).shadow(radius: 12, y: 8)
        let words = Group {
            Text(title).font(Self.titleFont.bold()).multilineTextAlignment(Self.side)
            SeriesLine(bookID: bookID).multilineTextAlignment(Self.side)
            Text(byline.dotted(type)).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(Self.side)
            if let pdf {
                Text((progress?.isFinished == true ? "\(pdf.detail) · Finished" : pdf.detail).dotted(type)).font(.subheadline).foregroundStyle(.secondary)
                mainButton("Read") { openFile(OpenedBookFile(bookID: bookID, title: title, file: pdf, among: extras)) }
            } else {
                Text((kind == .other ? BookSummary.noAudio
                      : DurationText.lengthAndLeft(duration: length, progress: progress, speed: app.library?.speed(of: bookID) ?? 1)).dotted(type)).font(.subheadline).foregroundStyle(.secondary)
                // It plays, as on the main page, or shows the book that does. The Mac has that in its bar already, and
                // leaves the page alone.
                mainButton(isPlaying ? "Now Playing" : progress.playWord, symbol: isPlaying ? nil : "play.fill") {
                    #if os(macOS)
                    if isPlaying { return openPlayer() }
                    #endif
                    Task {
                        await player.play(bookID)
                        #if !os(macOS)
                        if player.session?.libraryItemId == bookID { openPlayer() }
                        #endif
                    }
                }
                .disabled(kind == .other)
            }
            BookButtons {
                download()
                if pdf == nil, let upNext = app.upNext { UpNextButton(bookID: bookID, upNext: upNext) }
            }
            BookButtonsNote(bookID: bookID)
        }
        let files = Group {
            if !beside.isEmpty { BookFileRows(bookID: bookID, title: title, files: beside, client: client) }
        }
        let finish = Group {
            FinishButton(bookID: bookID, asksToFinish: $asksToFinish,
                         book: MarkedBook(id: bookID, title: title, author: author, duration: length))
                .font(.subheadline)
                .finishQuestion(isPresented: $asksToFinish) { await app.finish?.markFinished() }
            if let failure = player.failure(of: bookID) {
                Text(failure).font(.footnote).foregroundStyle(.red)
            }
        }
        let about = Group {
            if !summary.isEmpty {
                Text(summary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
            }
        }
        #if os(macOS)
        // A window has the width for the words beside the cover.
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 28) {
                cover
                VStack(alignment: .leading, spacing: 10) {
                    words
                    finish.tintedButtons().frame(maxWidth: .infinity)
                }
                .frame(maxWidth: 420)
            }
            .padding(.bottom, 8)
            files
            about
        }
        .padding()
        .frame(maxWidth: 900, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        #else
        return VStack(spacing: 10) {
            cover.padding(.bottom, 8)
            words
            files
            finish
            about
        }
        .padding()
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        #endif
    }

    #if os(macOS)
    private static let cover: CGFloat = 240, titleFont = Font.title, side = TextAlignment.leading
    #else
    private static let cover: CGFloat = 260, titleFont = Font.title2, side = TextAlignment.center
    #endif

    private func mainButton(_ words: String, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group { if let symbol { Label(words, systemImage: symbol) } else { Text(words) } }.onAccent().frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding(.top, 8)
    }

    private func byline(_ book: Book) -> String {
        book.narrator.isEmpty ? book.author : "\(book.author) · Read by \(book.narrator)"
    }

    private var isPlaying: Bool { player.session?.libraryItemId == bookID && player.isPlaying }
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
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if let openSeries, let place = app.browse?.series(of: bookID).first, let name = place.series {
            Button { openSeries(Shelf.id(.series, name)) } label: {
                // The arrow is part of the line, and never stands alone on the next.
                Text("\(name)\(place.number.map { " · Book\u{a0}\($0)".dotted(type) } ?? "")\u{a0}\(Image(systemName: "chevron.forward"))")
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

extension String {
    /// The dots between its parts never begin or end a line. With large text a part may need all of one: then each
    /// has its own.
    func dotted(_ type: DynamicTypeSize) -> String { replacing(" · ", with: type.isAccessibilitySize ? "\n" : "\u{a0}·\u{a0}") }
}

/// The two buttons of a book's page: side by side, both a little smaller where that is all it takes, else one under the
/// other.
struct BookButtons<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Group {
            if type.isAccessibilitySize {
                VStack(spacing: 10) { content }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { content }
                    HStack(spacing: 10) { content }.font(.footnote)
                    VStack(spacing: 10) { content }
                }
            }
        }
        .font(.subheadline)
        .padding(.top, 4)
    }
}

/// What went wrong with the two buttons, under them. A view of its own: a download moves often.
private struct BookButtonsNote: View {
    let bookID: String
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if case .failed(let reason) = app.downloads.state(of: bookID) { Text(reason).foregroundStyle(.secondary) }
            if let problem = app.upNext?.problem { Text(problem).foregroundStyle(.red) }
        }
        .font(.footnote)
        .multilineTextAlignment(.center)
    }
}

/// A button's words over all of its half, 44 points high with the border. They keep to one line, and a longer one takes
/// some of the other half.
struct HalfLabel: View {
    let title: String
    let symbol: String
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Label(title, systemImage: symbol).fixedSize(horizontal: !type.isAccessibilitySize, vertical: false).frame(maxWidth: .infinity, minHeight: 30)
    }
}

extension View {
    /// Asked before a download is removed.
    func removeQuestion(of bookID: String, isPresented: Binding<Bool>, isPDF: Bool) -> some View {
        modifier(RemoveQuestion(bookID: bookID, isPresented: isPresented, isPDF: isPDF))
    }
}

/// The book in the player goes on without its files, from the server, so it needs a connection from then on.
struct RemoveQuestion: ViewModifier {
    let bookID: String
    @Binding var isPresented: Bool
    let isPDF: Bool
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.confirmationDialog("Remove the download?", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Remove Download", role: .destructive) { app.downloads.delete(bookID) }
        } message: {
            Text(Self.words(isPDF: isPDF, isInPlayer: app.player?.session?.libraryItemId == bookID))
        }
    }

    static func words(isPDF: Bool, isInPlayer: Bool) -> String {
        isInPlayer ? "You are listening to this book. Without the download it needs a connection to go on. Your place is kept."
            : "The book stays in your library to \(isPDF ? "read" : "stream") or download again."
    }
}

/// Download or Remove Download in the menu of a book, in the player and anywhere else. How far a download is, and its
/// problems, are on the book's page.
struct DownloadMenuButton: View {
    let bookID: String
    @Binding var asksToRemove: Bool
    @Binding var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        switch app.downloads.state(of: bookID) {
        case .none: Button("Download", systemImage: "arrow.down.circle", action: download)
        case .failed: Button("Try Again", systemImage: "arrow.clockwise", action: download)
        case .downloaded: Button("Remove Download", systemImage: "trash") { asksToRemove = true }
        case .downloading: Button("Downloading", systemImage: "arrow.down.circle.dotted") {}.disabled(true)
        }
    }

    private func download() {
        Task {
            guard let client = app.client else { return }
            do {
                await app.downloads.download(try await client.book(bookID), client: client)
            } catch {
                problem = "Couldn't download the book. " + SignInModel.message(for: error)
            }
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
                Button { Task { await downloads.download(book, client: client) } } label: { HalfLabel(title: "Download", symbol: "arrow.down.circle") }
            case .downloading(let part):
                DownloadingButton(part: part) { Task { await downloads.cancel(book.id) } }
            case .downloaded:
                Button { confirmRemove = true } label: { HalfLabel(title: "Remove Download", symbol: "trash") }
                    .removeQuestion(of: book.id, isPresented: $confirmRemove, isPDF: book.kind == .pdf)
            case .failed:
                HStack {
                    Button { Task { await downloads.download(book, client: client) } } label: { HalfLabel(title: "Try Again", symbol: "arrow.clockwise") }
                    cancelButton
                }
            }
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity, minHeight: 44)
        .sensoryFeedback(trigger: downloads.state(of: book.id)) { _, now in
            switch now {
            case .downloaded: .success
            case .failed: .error
            default: nil
            }
        }
    }

    private var cancelButton: some View {
        Button("Cancel Download", systemImage: "xmark.circle") { Task { await downloads.cancel(book.id) } }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(minWidth: 44, minHeight: 44)
    }
}

/// The same button while its book comes: how far that is, and a tap stops it.
struct DownloadingButton: View {
    let part: Double
    let stop: () -> Void

    var body: some View {
        Button(action: stop) {
            HStack(spacing: 10) {
                ProgressView(value: part)
                Image(systemName: "stop.circle")
            }
            .frame(maxWidth: .infinity, minHeight: 30)
        }
        .accessibilityLabel("Cancel Download")
        .accessibilityValue("\(part.formatted(.percent.precision(.fractionLength(0)))) downloaded")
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
