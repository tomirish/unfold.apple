import SwiftUI
import UnfoldKit

// What the reader of PDFs and the reader of ebooks share.

/// A PDF or an ebook that comes with a book, asked for from its page or its player.
struct OpenedBookFile: Codable, Hashable, Identifiable {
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
    /// Shows one over everything, on the Mac in a window of its own.
    @Entry var openFile: @MainActor (OpenedBookFile) -> Void = { _ in }
}

/// A file on its way from the server: how far it is, and a way out.
struct FetchingFile: View {
    let file: BookFile
    let part: Double
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ProgressView(value: part) { Text("Getting the \(file.isPDF ? "PDF" : "ebook")") }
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
struct FilePlayerBar: View {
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

/// The reader for this kind of file.
struct BookFileScreen: View {
    let file: OpenedBookFile
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    let app: AppModel
    /// Nil on the Mac, where the player is in the other window.
    let openPlayer: (() -> Void)?

    var body: some View {
        if file.file.isPDF {
            PDFScreen(pdf: file, library: library, player: player, client: client, store: app.downloadStore, openPlayer: openPlayer)
        } else {
            EbookScreen(ebook: file, settings: app.ebooks, library: library, player: player, client: client, store: app.downloadStore, openPlayer: openPlayer)
        }
    }
}
