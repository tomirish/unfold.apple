import SwiftUI
import UnfoldKit

/// The books on this device and on their way to it, by series and in its order. One goes by a swipe, a series by the menu at its name.
struct DownloadsView: View {
    let tools: LibraryTools
    @Environment(AppModel.self) private var app
    @State private var sizes: [String: Int] = [:]
    @State private var leaving: DownloadGroup?

    private var downloads: DownloadsModel { app.downloads }
    private var groups: [DownloadGroup] { DownloadGroup.groups(of: downloads.downloaded + downloads.coming) }

    var body: some View {
        List {
            if let reason = app.ahead?.waitingReason {
                Section { Label(reason, systemImage: "exclamationmark.triangle").font(.subheadline).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).inLibraryList() }
            }
            if groups.isEmpty {
                Section {
                    ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                           description: Text("Download a book from its page to listen with no connection."))
                        .listRowSeparator(.hidden)
                }
            }
            ForEach(groups) { group in section(group) }
            if let ahead = app.ahead, !ahead.waiting.isEmpty { waiting(ahead) }
        }
        .listStyle(.plain)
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
                DownloadRow(book: book, size: sizes[book.id], tools: tools)
                    .inLibraryList()
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) { Task { await downloads.remove([book.id]) } }.tint(.red)
                    }
            }
        } header: {
            HStack {
                ListHeading(group.series?.name ?? (groups.count == 1 ? "Books" : "Other Books"))
                Spacer()
                if group.books.count > 1 {
                    Menu("Remove", systemImage: "ellipsis") {
                        Button("Remove All \(group.books.count)", systemImage: "trash", role: .destructive) { leaving = group }
                    }
                    .labelStyle(.iconOnly)
                    .font(.body)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("\(group.series?.name ?? "Other Books") options")
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16))
        }
    }

    private func waiting(_ ahead: AheadDownloads) -> some View {
        Section {
            ForEach(ahead.waiting) { book in
                LibraryRow(book: tools.summary(of: book), note: book.size > 0 ? Self.text(book.size) : nil, tools: tools)
                    .inLibraryList()
                    .swipeActions {
                        Button("Skip", systemImage: "xmark.circle", role: .destructive) { ahead.skip(book.id) }.tint(.red)
                    }
            }
        } header: {
            ListHeading("Waiting").listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16))
        } footer: {
            Text(ahead.usesMobileData ? "These come after the ones above, in the order they play."
                                      : "These come after the ones above, in the order they play, over Wi-Fi only.")
                .panelFooter()
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        }
    }

    /// Reads the disk beside the screen.
    private func measure() async {
        let store = app.downloadStore, books = downloads.downloaded
        sizes = await Task.detached { Dictionary(books.map { ($0.id, store.size(of: $0)) }, uniquingKeysWith: { a, _ in a }) }.value
    }

    static func text(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

/// One download: the library's row with its size once it is here, and before that how far it is, with a way to hold
/// it, to go on, or to try again. A view of its own, as the way here moves many times a second.
struct DownloadRow: View {
    let book: DownloadedBook
    let size: Int?
    let tools: LibraryTools
    @Environment(AppModel.self) private var app
    @ScaledMetric(relativeTo: .headline) private var scaled = LibraryRow.cover
    @Environment(\.dynamicTypeSize) private var type

    private var downloads: DownloadsModel { app.downloads }

    var body: some View {
        switch downloads.state(of: book.id) {
        case .downloading(let part):
            let isPaused = downloads.isPaused(book.id)
            row {
                ProgressView(value: part).accessibilityLabel("Downloading")
                Text((isPaused ? "Paused at " : "") + part.formatted(.percent.precision(.fractionLength(0))))
                    .foregroundStyle(.secondary).monospacedDigit()
            } action: {
                if isPaused {
                    button("Resume Download,", "arrow.down.circle") { await downloads.goOn(book.id) }
                } else {
                    button("Pause Download,", "pause.circle") { await downloads.pause(book.id) }
                }
            }
        case .failed(let reason):
            row { Text(reason).foregroundStyle(.red) } action: { button("Try Again,", "arrow.clockwise.circle") { await downloads.goOn(book.id) } }
        default:
            LibraryRow(book: book.summary, note: size.map { DownloadsView.text(Int64($0)) }, tools: tools)
        }
    }

    private func row(@ViewBuilder detail: () -> some View, @ViewBuilder action: () -> some View) -> some View {
        let detail = detail(), action = action()
        return RowStack(spacing: 4) {
            RowStack {
                CoverView(bookID: book.id, client: tools.client, size: min(scaled, 90))
                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title).font(.headline).lineLimit(type.isAccessibilitySize ? nil : 2)
                    detail.font(.footnote)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            action
        }
        .padding(.vertical, 8)
    }

    private func button(_ title: String, _ symbol: String, _ act: @escaping () async -> Void) -> some View {
        Button("\(title) \(book.title)", systemImage: symbol) { Task { await act() } }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title)
            .frame(minWidth: 44, minHeight: 44)
    }
}
