import PDFKit
import SwiftUI
import UnfoldKit

/// A PDF of a book, asked for from its page or its player.
struct OpenedPDF: Codable, Hashable, Identifiable {
    let bookID: String
    /// The book's.
    let title: String
    let file: BookFile
    /// What another app gets it as.
    let sharedName: String

    /// `files` are all that come with the book.
    init(bookID: String, title: String, file: BookFile, among files: [BookFile]) {
        self.bookID = bookID
        self.title = title
        self.file = file
        sharedName = file.sharedName(title: title, isOnly: files.count == 1)
    }

    var id: String { "\(bookID)|\(file.id)" }
}

extension EnvironmentValues {
    /// Shows a PDF over everything, on the Mac in a window of its own.
    @Entry var openPDF: @MainActor (OpenedPDF) -> Void = { _ in }
}

/// The way to the PDF of the book in the player, or to each of several. Nothing without one.
struct PDFButton: View {
    let player: Player
    @Environment(\.openPDF) private var openPDF

    var body: some View {
        if let session = player.session {
            let all = session.extras.filter(\.isPDF).map {
                OpenedPDF(bookID: session.libraryItemId, title: session.displayTitle ?? "", file: $0, among: session.extras)
            }
            if all.count == 1 {
                Button("Open the PDF", systemImage: "doc.richtext") { openPDF(all[0]) }
            } else if !all.isEmpty {
                Menu("Open a PDF", systemImage: "doc.richtext") {
                    ForEach(all) { pdf in Button(pdf.file.name) { openPDF(pdf) } }
                }
            }
        }
    }
}

/// A PDF over all of the window, for looking at while the book plays on: the small player is at its foot. It opens
/// at the page it was left at.
struct PDFScreen: View {
    let pdf: OpenedPDF
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    /// Goes to the player from the bar. Nil on the Mac, where that is in the other window.
    let openPlayer: (() -> Void)?
    private let places: PDFPlaces
    @State private var file: OpenedFile
    @State private var document: PDFDocument?
    @State private var tries = 0
    @State private var tools = PDFTools()
    #if os(macOS)
    @State private var search = PDFSearch()
    @State private var words = ""
    #endif
    @Environment(\.dismiss) private var dismiss

    init(pdf: OpenedPDF, library: LibraryModel, player: Player, client: ABSClient, store: DownloadStore, openPlayer: (() -> Void)?) {
        self.pdf = pdf
        self.library = library
        self.player = player
        self.client = client
        self.openPlayer = openPlayer
        places = PDFPlaces(store: store)
        _file = State(initialValue: OpenedFile(pdf.file, of: pdf.bookID, store: store, client: client))
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    PDFPlayerBar(library: library, player: player, client: client, open: openPlayer)
                        #if os(iOS)
                        // Its place stays, or the pages would be fitted anew.
                        .opacity(tools.isSearching ? 0 : 1)
                        .allowsHitTesting(!tools.isSearching)
                        .accessibilityHidden(tools.isSearching)
                        #endif
                }
                // The search brings the keyboard, and the pages would be fitted into what is left.
                .ignoresSafeArea(.keyboard)
                .background(.background.secondary)
                .navigationTitle(pdf.title)
                .inlineTitle()
                .toolbar { buttons }
                #if os(macOS)
                .searchable(text: $words, prompt: "Search the PDF")
                .onSubmit(of: .search) { search.next() }
                .onChange(of: words) { search.look(for: words, with: tools) }
                .navigationSubtitle(search.found.isEmpty ? "" : "\(search.index + 1) of \(search.found.count) found")
                #endif
        }
        .task(id: tries) {
            document = nil
            await file.open()
            await read()
        }
        .onDisappear { file.close() }
    }

    @ViewBuilder private var content: some View {
        switch file.state {
        case .ready:
            if let document {
                PDFPages(document: document, start: places.page(of: pdf.file, in: pdf.bookID), tools: tools) {
                    places.left(pdf.file, in: pdf.bookID, at: $0)
                }
            } else {
                ProgressView()
            }
        case .fetching(let part):
            FetchingPDF(file: pdf.file, part: part) { dismiss() }
        case .failed(let reason):
            ContentUnavailableView {
                Label("Can't Open the PDF", systemImage: "exclamationmark.triangle")
            } description: {
                Text(reason)
            } actions: {
                Button("Try Again") { tries += 1 }
            }
        case .closed:
            Color.clear
        }
    }

    @ToolbarContentBuilder private var buttons: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .cancellationAction) {
            Button("Close", systemImage: "xmark") { dismiss() }
        }
        #endif
        if document != nil, case .ready(let url) = file.state {
            #if os(iOS)
            ToolbarItem(placement: .topBarTrailing) {
                Button("Search", systemImage: "magnifyingglass") { tools.search() }.keyboardShortcut("f")
            }
            #endif
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: SharedPDF(url: url, name: pdf.sharedName), preview: SharePreview(pdf.sharedName))
            }
        }
    }

    /// Beside the screen's own work: a large file takes a moment.
    private func read() async {
        guard case .ready(let url) = file.state else { return }
        struct Found: @unchecked Sendable { let document: PDFDocument? }
        let found = await Task.detached { Found(document: PDFDocument(url: url)) }.value.document
        guard !Task.isCancelled else { return }
        if let found, found.isLocked || found.pageCount > 0 { document = found } else { file.couldNotRead() }
    }
}

/// A PDF on its way from the server: how far it is, and a way out.
private struct FetchingPDF: View {
    let file: BookFile
    let part: Double
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ProgressView(value: part) { Text("Getting the PDF") }
                .frame(maxWidth: 280)
            Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            Button("Cancel", role: .cancel, action: cancel).buttonStyle(.bordered)
        }
        .padding()
    }

    private var detail: String {
        guard file.size > 0 else { return part.formatted(.percent.precision(.fractionLength(0))) }
        return "\(Int64(Double(file.size) * part).formatted(.byteCount(style: .file))) of \(file.size.formatted(.byteCount(style: .file)))"
    }
}

/// The book in the player, below the pages. Nothing before a book is loaded. A view of its own: it follows the time.
private struct PDFPlayerBar: View {
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    let open: (() -> Void)?

    var body: some View {
        if player.session != nil, let book = CurrentBook(player: player, library: library) {
            MiniPlayerBar(book: book, player: player, client: client, open: open)
                #if os(macOS)
                .buttonStyle(.borderless)
                #endif
                .frame(height: 56)
                .frame(maxWidth: 560)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal)
                .padding(.vertical, 8)
        }
    }
}

/// A PDF as it is given to another app.
private struct SharedPDF: Transferable {
    let url: URL
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { SentTransferredFile($0.url) }.suggestedFileName { $0.name }
    }
}
