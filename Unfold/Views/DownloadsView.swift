import SwiftUI
import UnfoldKit

/// The books on this device and on their way to it, by series and in its order, with the room they take
/// and the room left. One goes by a swipe, a series by the menu at its name.
struct DownloadsView: View {
    @Environment(AppModel.self) private var app
    @State private var sizes: [String: Int] = [:]
    @State private var room: Int64?
    @State private var leaving: DownloadGroup?

    private var downloads: DownloadsModel { app.downloads }
    private var groups: [DownloadGroup] { DownloadGroup.groups(of: downloads.downloaded + downloads.coming) }

    var body: some View {
        List {
            if let reason = app.ahead?.waitingReason {
                Section { Label(reason, systemImage: "exclamationmark.triangle").font(.subheadline) }
            }
            if groups.isEmpty {
                Section {
                    ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                           description: Text("Download a book from its page to listen with no connection."))
                }
            }
            ForEach(groups) { group in section(group) }
            if let ahead = app.ahead, !ahead.waiting.isEmpty { waiting(ahead) }
            if let ahead = app.ahead, let upNext = app.upNext {
                Section {
                    UpNextSettingsRows(upNext: upNext, ahead: ahead)
                } header: {
                    Text("Up Next")
                } footer: {
                    Text(UpNextSettingsRows.explanation)
                }
            }
            Section {
                LabeledContent("Books on This Device", value: "\(downloads.downloaded.count)")
                LabeledContent("Room They Take", value: Self.text(Int64(sizes.values.reduce(0, +))))
                if let room { LabeledContent("Room Left", value: Self.text(room)) }
            }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: downloads.downloaded.map(\.id)) { await measure() }
        .confirmationDialog("Remove these downloads?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
                            titleVisibility: .visible, presenting: leaving) { group in
            Button("Remove \(group.books.count) Books", role: .destructive) { Task { await downloads.remove(group.books.map(\.id)) } }
        } message: { _ in
            Text("They stay in your library, and so does your place in each.")
        }
    }

    private func section(_ group: DownloadGroup) -> some View {
        Section {
            ForEach(group.books) { book in
                DownloadRow(book: book, size: sizes[book.id], downloads: downloads, client: app.client)
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) { Task { await downloads.remove([book.id]) } }
                    }
            }
        } header: {
            HStack {
                Text(group.series?.name ?? (groups.count == 1 ? "Books" : "Other Books"))
                Spacer()
                if group.books.count > 1 {
                    Menu("Remove", systemImage: "ellipsis") {
                        Button("Remove All \(group.books.count)", systemImage: "trash", role: .destructive) { leaving = group }
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityLabel("\(group.series?.name ?? "Other Books") options")
                }
            }
        }
    }

    private func waiting(_ ahead: AheadDownloads) -> some View {
        Section {
            ForEach(ahead.waiting) { book in
                if let client = app.client {
                    BookRow(book: book.summary, detail: book.size > 0 ? Self.text(book.size) : book.author, client: client)
                        .swipeActions {
                            Button("Skip", systemImage: "xmark.circle", role: .destructive) { ahead.skip(book.id) }
                        }
                }
            }
        } header: {
            Text("Waiting")
        } footer: {
            Text(ahead.usesMobileData ? "These come after the ones above, in the order they play."
                                      : "These come after the ones above, in the order they play, over Wi-Fi only.")
        }
    }

    /// Reads the disk beside the screen.
    private func measure() async {
        let store = app.downloadStore, books = downloads.downloaded
        (sizes, room) = await Task.detached {
            (Dictionary(books.map { ($0.id, store.size(of: $0)) }, uniquingKeysWith: { a, _ in a }), store.room)
        }.value
    }

    static func text(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

/// One download: its size once it is here, and before that how far it is, with a way to hold it, to go
/// on, or to try again. A view of its own, as the way here moves many times a second.
struct DownloadRow: View {
    let book: DownloadedBook
    let size: Int?
    let downloads: DownloadsModel
    let client: ABSClient?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            if let client { CoverView(bookID: book.id, client: client, size: 48) }
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title).font(.headline)
                switch downloads.state(of: book.id) {
                case .downloading(let part):
                    ProgressView(value: part).accessibilityLabel("Downloading")
                    Text((downloads.isPaused(book.id) ? "Paused at " : "") + part.formatted(.percent.precision(.fractionLength(0))))
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                case .failed(let reason):
                    Text(reason).font(.subheadline).foregroundStyle(.red)
                default:
                    Text([book.author, size.map { DownloadsView.text(Int64($0)) }].compactMap(\.self).joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
            action
        }
    }

    @ViewBuilder private var action: some View {
        switch downloads.state(of: book.id) {
        case .downloading where downloads.isPaused(book.id):
            button("Resume", "play.circle") { await downloads.goOn(book.id) }
        case .downloading:
            button("Pause", "pause.circle") { await downloads.pause(book.id) }
        case .failed:
            button("Try Again", "arrow.clockwise.circle") { await downloads.goOn(book.id) }
        default:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).accessibilityLabel("Downloaded")
        }
    }

    private func button(_ title: String, _ symbol: String, _ act: @escaping () async -> Void) -> some View {
        Button("\(title) \(book.title)", systemImage: symbol) { Task { await act() } }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title2)
            .frame(minWidth: 44, minHeight: 44)
    }
}
