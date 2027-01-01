import Foundation
import Observation

/// A file that comes with a book beside its audio: a PDF with its maps, or the book as an ebook.
public struct BookFile: Codable, Sendable, Hashable, Identifiable {
    /// What the server treats as an ebook.
    public enum Format: String, Codable, Sendable {
        case pdf, epub, mobi, azw3, cbr, cbz

        public var title: String { rawValue.uppercased() }
    }

    /// The server's number for the file, plain enough for a path.
    public let id: String
    /// What the server calls it. To show only: on the device it is `fileName`.
    public let name: String
    public let format: Format
    /// In bytes. 0 when the server doesn't say.
    public let size: Int64

    public var isPDF: Bool { format == .pdf }
    /// Whether it opens in the app. The rest is for another one.
    public var opensHere: Bool { format == .pdf || format == .epub }

    /// "PDF · 4 MB".
    public var detail: String { size > 0 ? "\(format.title) · \(size.formatted(.byteCount(style: .file)))" : format.title }

    /// Where it lies, in the book's folder or in one of its own.
    public var fileName: String { "\(Self.prefix)\(DownloadStore.safe(id)).\(format.rawValue)" }

    /// The name to offer where the listener shares it: the book's title, and the file's own name too when it is one of
    /// several. The system makes the file of that name, so nothing in it may lead elsewhere.
    public func sharedName(title: String, isOnly: Bool) -> String {
        let ending = ".\(format.rawValue)"
        let own = name.lowercased().hasSuffix(ending) ? String(name.dropLast(ending.count)) : name
        var plain = Self.plain(isOnly ? [title] : [title, own])
        // A file system takes 255 bytes.
        while plain.utf8.count > 200 { plain.removeLast() }
        return plain.isEmpty ? fileName : plain + ending
    }

    private static func plain(_ parts: [String]) -> String {
        parts.map { part in
            let scalars = part.unicodeScalars.filter { ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) }
            let text = String(scalars.map { "/\\:".unicodeScalars.contains($0) ? "-" : Character($0) })
            return String(text.drop { $0 == "." || $0 == "-" || $0 == " " })
        }.filter { !$0.isEmpty }.joined(separator: " - ")
    }

    private static let prefix = "extra-"

    /// Whether a file in a book's folder is one of these, and not its audio.
    public static func isOne(_ fileName: String) -> Bool { fileName.hasPrefix(prefix) }
}

/// What there is of a book: to hear, to hear with a PDF beside it, or only a PDF to read.
public enum BookKind: Sendable {
    case audio, audioAndPDF, pdf
    /// Neither: an ebook for another app, or nothing at all.
    case other

    init(hasAudio: Bool, hasPDF: Bool) {
        self = switch (hasAudio, hasPDF) {
        case (true, false): .audio
        case (true, true): .audioAndPDF
        case (false, true): .pdf
        case (false, false): .other
        }
    }
}

/// A row of an item's `libraryFiles`, or its `ebookFile`.
struct RawFile: Decodable {
    struct Metadata: Decodable {
        let filename: String?
        let ext: String?
        let size: Int64?
    }
    let ino: String
    let fileType: String?
    let ebookFormat: String?
    let metadata: Metadata?

    /// Nil for the audio and the pictures, for a format nobody knows, and for a number that is no plain one.
    var bookFile: BookFile? {
        guard fileType == nil || fileType == "ebook", !ino.isEmpty, DownloadStore.safe(ino) == ino else { return nil }
        let name = String(String.UnicodeScalarView((metadata?.filename ?? "").unicodeScalars.filter {
            ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
        }))
        let kinds = [metadata?.ext, ebookFormat, name.split(separator: ".").last.map(String.init)].compactMap(\.self)
        guard let format = kinds.lazy.compactMap({ BookFile.Format(rawValue: $0.lowercased().replacing(".", with: "")) }).first else { return nil }
        return BookFile(id: ino, name: name.isEmpty ? format.title : name, format: format, size: max(metadata?.size ?? 0, 0))
    }
}

extension RawItem {
    /// The main ebook first, then the rest in the server's order.
    var extras: [BookFile] {
        let all = [media.ebookFile?.value].compactMap { $0?.bookFile } + (libraryFiles ?? []).compactMap { $0.value?.bookFile }
        var seen: Set<String> = []
        return all.filter { seen.insert($0.id).inserted }
    }
}

extension ABSClient {
    private func path(to file: BookFile, of bookID: String) -> String { "api/items/\(bookID)/ebook/\(file.id)" }

    func downloadJob(for file: BookFile, of bookID: String) -> DownloadJob {
        DownloadJob(bookID: bookID, url: server.endpoint(path(to: file, of: bookID)), fileName: file.fileName)
    }

    /// Fetches a file to this place on the device, not into memory: some have 150 MB. `progress` is 0 to 1.
    func fetch(_ file: BookFile, of bookID: String, to place: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let status = try await answer(to: path(to: file, of: bookID)) { try await $0.download($1, to: place, progress: progress) }
        guard status == 200 else { throw ABSError.server(status) }
    }
}

/// One of a book's files, opened: from its download, or fetched for as long as it is open.
@MainActor
@Observable
public final class OpenedFile {
    public enum State: Equatable, Sendable {
        case closed
        /// How much of it is here, 0 to 1.
        case fetching(Double)
        case ready(URL)
        case failed(String)
    }

    public private(set) var state = State.closed
    public let file: BookFile
    public let bookID: String
    private let store: DownloadStore
    private let client: ABSClient
    /// Holds what was fetched only for now.
    private let folder: URL

    public init(_ file: BookFile, of bookID: String, store: DownloadStore, client: ABSClient) {
        self.file = file
        self.bookID = bookID
        self.store = store
        self.client = client
        folder = store.openedFolder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    public func open() async {
        let kept = store.fileURL(for: bookID, name: file.fileName)
        if FileManager.default.fileExists(atPath: kept.path(percentEncoded: false)) {
            state = .ready(kept)
            return
        }
        state = .fetching(0)
        let place = folder.appending(path: file.fileName, directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await client.fetch(file, of: bookID, to: place) { [weak self] part in
                Task { @MainActor in self?.reached(part) }
            }
            try Task.checkCancellation()
            state = .ready(place)
        } catch is CancellationError {
            close()
        } catch {
            close()
            state = .failed(Self.reason(error))
        }
    }

    /// Reports can arrive in another order than they were sent.
    private func reached(_ part: Double) {
        if case .fetching(let now) = state, part > now { state = .fetching(min(part, 1)) }
    }

    /// What is there is no file of its kind. It goes, from the download too, so that Try Again fetches it.
    public func couldNotRead() {
        if case .ready(let url) = state { try? FileManager.default.removeItem(at: url) }
        state = .failed("This \(file.format.title) can't be read. The file on your server may be damaged.")
    }

    /// Nothing of it stays but what belongs to a download.
    public func close() {
        try? FileManager.default.removeItem(at: folder)
        state = .closed
    }

    private static func reason(_ error: any Error) -> String {
        switch error {
        case ABSError.server(400), ABSError.server(404): "Your server doesn't have this file anymore."
        case let error as ABSError: error.message
        default: DownloadProblem(saving: error) == .diskFull ? DownloadProblem.diskFull.reason : "Couldn't save the file on this device."
        }
    }
}

/// The page each PDF was left at. Kept on this device alone: the server has one reading place for a book, on the
/// same record as the place of the listening.
public struct PDFPlaces: Sendable {
    private let places: KeptPlaces<Int>

    public init(store: DownloadStore) { places = KeptPlaces("pages", store: store) }

    /// Counted from 0, as PDFKit does.
    public func page(of file: BookFile, in bookID: String) -> Int { places[file, bookID] ?? 0 }

    public func left(_ file: BookFile, in bookID: String, at page: Int) { places.keep(page, of: file, in: bookID) }

    /// For signing out.
    public func forgetAll() { places.forgetAll() }
}

/// The place each ebook was left at, kept as those of the PDFs are.
public struct EbookPlaces: Sendable {
    private let places: KeptPlaces<EbookPlace>

    public init(store: DownloadStore) { places = KeptPlaces("ebook-places", store: store) }

    public func place(of file: BookFile, in bookID: String) -> EbookPlace? { places[file, bookID] }

    public func left(_ file: BookFile, in bookID: String, at place: EbookPlace) { places.keep(place, of: file, in: bookID) }

    public func forgetAll() { places.forgetAll() }
}

private struct KeptPlaces<Place: Codable & Sendable>: Sendable {
    private let url: URL

    init(_ name: String, store: DownloadStore) { url = store.root.appending(path: "\(name).json", directoryHint: .notDirectory) }

    subscript(_ file: BookFile, _ bookID: String) -> Place? { all()[Self.key(file, bookID)] }

    func keep(_ place: Place, of file: BookFile, in bookID: String) {
        var places = all()
        places[Self.key(file, bookID)] = place
        try? JSONEncoder().encode(places).write(to: url, options: .atomic)
    }

    func forgetAll() { try? FileManager.default.removeItem(at: url) }

    private func all() -> [String: Place] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Place].self, from: $0) } ?? [:]
    }

    private static func key(_ file: BookFile, _ bookID: String) -> String { "\(bookID)|\(file.id)" }
}

extension DownloadStore {
    /// Files that are open and not downloaded. Among the downloads, so that `claim` clears it for someone else.
    var openedFolder: URL { root.appending(path: ".opened", directoryHint: .isDirectory) }

    /// What an Unfold that was closed with a file open left behind, and everything at sign-out.
    public func clearOpened() { try? FileManager.default.removeItem(at: openedFolder) }

    /// The PDFs of a download that are not here. It is complete without them.
    func missingPDFs(of book: DownloadedBook) -> [BookFile] {
        (book.extras ?? []).filter {
            $0.isPDF && !FileManager.default.fileExists(atPath: fileURL(for: book.id, name: $0.fileName).path(percentEncoded: false))
        }
    }
}
