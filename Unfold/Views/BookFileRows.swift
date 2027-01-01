import SwiftUI
import UnfoldKit

/// What comes with a book beside the audio, on its page. A PDF and an EPUB open here; any other ebook is for
/// another app.
struct BookFileRows: View {
    let bookID: String
    let title: String
    let files: [BookFile]
    let client: ABSClient

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // One file says it itself.
            if files.count > 1 {
                Text("Comes with this book").font(.footnote).foregroundStyle(.secondary).padding(.leading, 14).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                ForEach(files) { file in
                    if file != files.first { Divider().padding(.leading, 14) }
                    let name = files.count > 1 ? file.name : "Comes with this book"
                    if file.opensHere {
                        ReadRow(name: name, opened: OpenedBookFile(bookID: bookID, title: title, file: file, among: files))
                    } else {
                        SharedRow(name: name, sharedName: file.sharedName(title: title, isOnly: files.count == 1), bookID: bookID, file: file, client: client)
                    }
                }
            }
            .background(.fill.tertiary, in: .rect(cornerRadius: 18))
        }
        .padding(.top, 6)
    }
}

private struct ReadRow: View {
    let name: String
    let opened: OpenedBookFile
    @Environment(\.openFile) private var openFile

    var body: some View {
        Button { openFile(opened) } label: {
            BookFileLabel(name: name, format: opened.file.format, detail: opened.file.detail) { Image(systemName: "chevron.forward") }
        }
        .buttonStyle(.plain)
        .accessibilityHint(opened.file.isPDF ? "Opens the PDF" : "Opens the ebook")
    }
}

/// A tap fetches the ebook, unless it is here, and then offers it to other apps.
private struct SharedRow: View {
    let name: String
    let sharedName: String
    let bookID: String
    let file: BookFile
    let client: ABSClient
    @Environment(AppModel.self) private var app
    @State private var opened: OpenedFile?
    @State private var work: Task<Void, Never>?
    @State private var shared: SharedFile?

    var body: some View {
        Group {
            switch opened?.state {
            case .fetching(let part):
                BookFileLabel(name: name, format: file.format, detail: file.detail) {
                    ProgressView(value: part).frame(width: 60).accessibilityLabel("Getting the ebook")
                    Button("Cancel", systemImage: "xmark.circle") { work?.cancel() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .frame(minWidth: 44, minHeight: 44)
                }
            case .failed(let reason):
                Button(action: share) {
                    BookFileLabel(name: name, format: file.format, detail: reason, isProblem: true) { Image(systemName: "arrow.clockwise") }
                }
                .accessibilityHint("Tries again")
            default:
                Button(action: share) {
                    BookFileLabel(name: name, format: file.format, detail: file.detail) { Image(systemName: "square.and.arrow.up") }
                }
                .accessibilityHint("Offers the ebook to other apps")
            }
        }
        .buttonStyle(.plain)
        .shareSheet($shared) { opened?.close() }
        .onDisappear { work?.cancel() }
    }

    private func share() {
        let file = OpenedFile(file, of: bookID, store: app.downloadStore, client: client)
        opened = file
        work = Task {
            await file.open()
            if case .ready(let url) = file.state { shared = SharedFile(url: url, name: sharedName) }
        }
    }
}

/// A sheet of paper with the kind of file on it, the name, and what a tap does at the end of the line.
private struct BookFileLabel<End: View>: View {
    let name: String
    let format: BookFile.Format
    let detail: String
    var isProblem = false
    @ViewBuilder let end: End

    var body: some View {
        HStack(spacing: 12) {
            Text(format.title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(format == .pdf ? Color(red: 0.78, green: 0.12, blue: 0.12) : Color(red: 0.05, green: 0.36, blue: 0.5))
                .frame(width: 34, height: 42)
                .background(.white, in: .rect(cornerRadius: 5))
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.black.opacity(0.15)) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(3).truncationMode(.middle)
                Text(detail).font(.footnote).foregroundStyle(isProblem ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            end.foregroundStyle(.secondary).font(.footnote.weight(.semibold))
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

struct SharedFile: Identifiable {
    let url: URL
    /// What another app gets it as.
    let name: String
    var id: URL { url }

    /// The file under that name, beside itself: some apps take the file's own and not the one suggested.
    var named: URL {
        let place = url.deletingLastPathComponent().appending(path: name, directoryHint: .notDirectory)
        try? FileManager.default.linkItem(at: url, to: place)
        return FileManager.default.fileExists(atPath: place.path(percentEncoded: false)) ? place : url
    }

    /// The system adds the ending to the name.
    var provider: NSItemProvider? {
        let provider = NSItemProvider(contentsOf: named)
        provider?.suggestedName = (name as NSString).deletingPathExtension
        return provider
    }
}

extension View {
    /// The system's sheet to give a file to another app. `done` once that is over.
    @ViewBuilder func shareSheet(_ file: Binding<SharedFile?>, done: @escaping () -> Void) -> some View {
        #if os(macOS)
        background { SharePicker(file: file) }
        #else
        sheet(item: file) { ShareSheet(file: $0, done: done).presentationDetents([.medium, .large]).ignoresSafeArea() }
        #endif
    }
}

#if os(macOS)
/// Opens beside the row. The file stays until Unfold opens the next time: the other app may still read it.
private struct SharePicker: NSViewRepresentable {
    @Binding var file: SharedFile?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        guard let file, let provider = file.provider else { return }
        Task {
            self.file = nil
            NSSharingServicePicker(items: [provider]).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        }
    }
}
#else
private struct ShareSheet: UIViewControllerRepresentable {
    let file: SharedFile
    let done: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let items = UIActivityItemsConfiguration(itemProviders: [file.provider].compactMap(\.self))
        items.perItemMetadataProvider = { [name = file.name] _, key in key == .title ? name : nil }
        let sheet = UIActivityViewController(activityItemsConfiguration: items)
        sheet.completionWithItemsHandler = { _, _, _, _ in done() }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
#endif
