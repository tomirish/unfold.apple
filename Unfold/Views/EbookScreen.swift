import SwiftUI
import UnfoldKit

/// An ebook over all of the window, read while the audiobook plays on: the small player is at its foot, as with a PDF. It
/// opens at the spot it was left at.
struct EbookScreen: View {
    let ebook: OpenedBookFile
    let settings: EbookSettings
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    /// Goes to the player from the bar. Nil on the Mac, where that is in the other window.
    let openPlayer: (() -> Void)?
    private let places: EbookPlaces
    @State private var file: OpenedFile
    @State private var reader: EbookReader?
    @State private var search: EbookSearch?
    @State private var problem: Ebook.Problem?
    @State private var tries = 0
    @State private var panel: EbookPanel?
    @State private var shared: SharedFile?
    /// Another app may still be reading it.
    @State private var wasShared = false
    @Environment(\.self) private var environment
    @Environment(\.dismiss) private var dismiss

    init(ebook: OpenedBookFile, settings: EbookSettings, library: LibraryModel, player: Player, client: ABSClient, store: DownloadStore, openPlayer: (() -> Void)?) {
        self.ebook = ebook
        self.settings = settings
        self.library = library
        self.player = player
        self.client = client
        self.openPlayer = openPlayer
        places = EbookPlaces(store: store)
        _file = State(initialValue: OpenedFile(ebook.file, of: ebook.bookID, store: store, client: client))
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) { FilePlayerBar(library: library, player: player, client: client, open: openPlayer) }
                // The search brings the keyboard, and the pages would be laid out for what is left.
                .ignoresSafeArea(.keyboard)
                .background { look.paper.ignoresSafeArea() }
                .navigationTitle(hasTitle ? ebook.title : "")
                .inlineTitle()
                .toolbar { buttons }
        }
        .shareSheet($shared) {}
        .mode(settings.pages)
        .task(id: tries) { await open() }
        .onChange(of: look) { reader?.look = look }
        .onDisappear { if !wasShared { file.close() } }
    }

    /// A narrow window has no room for it beside the buttons, and a closed Duo would give it a line above the text.
    private var hasTitle: Bool {
        #if os(iOS)
        environment.horizontalSizeClass == .regular
        #else
        true
        #endif
    }

    private var look: EbookLook {
        let accent = environment.accent.resolve(in: environment)
        return EbookLook(points: settings.points, font: settings.font, pages: settings.pages, isDark: environment.colorScheme == .dark,
                         accent: RGB(red: Double(accent.red), green: Double(accent.green), blue: Double(accent.blue)).hex)
    }

    @ViewBuilder private var content: some View {
        if let problem = problem ?? (reader?.hasFailed == true ? .damaged : nil) {
            cannotOpen(problem.reason)
        } else {
            switch file.state {
            case .ready:
                if let reader, let search {
                    EbookSpread(reader: reader, panel: $panel)
                        // From the page and not from the button: the system takes that away under the popover when the phone folds,
                        // and has nothing to show it from.
                        .popover(item: $panel, attachmentAnchor: .point(.topTrailing), arrowEdge: .top) {
                            content(of: $0, reader, search)
                                .mode(settings.pages)
                                // The system's own stays as dark as the phone is, around paper too.
                                .presentationBackground(.regularMaterial)
                        }
                } else {
                    ProgressView()
                }
            case .fetching(let part):
                FetchingFile(file: ebook.file, part: part) { dismiss() }
            case .failed(let reason):
                cannotOpen(reason)
            case .closed:
                Color.clear
            }
        }
    }

    private func cannotOpen(_ reason: String) -> some View {
        ContentUnavailableView {
            Label("Can't Open the Ebook", systemImage: "exclamationmark.triangle")
        } description: {
            Text(reason)
        } actions: {
            if case .ready = file.state { Button("Share", systemImage: "square.and.arrow.up", action: share).buttonStyle(.borderedProminent) }
            // What is protected stays so.
            if problem == nil || problem == .damaged { Button("Try Again") { tries += 1 } }
        }
    }

    @ToolbarContentBuilder private var buttons: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .cancellationAction) {
            Button("Close", systemImage: "xmark") { dismiss() }
        }
        #endif
        if let reader, let search, !reader.hasFailed {
            ToolbarItemGroup(placement: .primaryAction) {
                toggle(.text, "Text", "textformat.size")
                toggle(.contents, "Chapters", "list.bullet")
                toggle(.search, "Search", "magnifyingglass").keyboardShortcut("f")
                Button("Share", systemImage: "square.and.arrow.up", action: share)
            }
        }
    }

    private func toggle(_ which: EbookPanel, _ name: String, _ symbol: String) -> some View {
        Toggle(name, systemImage: symbol, isOn: Binding { panel == which } set: { panel = $0 ? which : nil })
    }

    @ViewBuilder private func content(of panel: EbookPanel, _ reader: EbookReader, _ search: EbookSearch) -> some View {
        switch panel {
        case .text: EbookTextPanel(settings: settings)
        case .contents: EbookContentsPanel(reader: reader) { self.panel = nil }
        case .search: EbookSearchPanel(reader: reader, search: search) { self.panel = nil }
        }
    }

    private func share() {
        guard case .ready(let url) = file.state else { return }
        wasShared = true
        shared = SharedFile(url: url, name: ebook.sharedName)
    }

    private func open() async {
        reader = nil
        search = nil
        problem = nil
        file.close()
        await file.open()
        guard case .ready(let url) = file.state else { return }
        do {
            // Beside the screen's own work: a large file takes a moment.
            let book = try await Task.detached { try Ebook(url: url) }.value
            let places = places, ebook = ebook
            let opened = try await EbookReader.open(book, at: places.place(of: ebook.file, in: ebook.bookID), look: look) { places.left(ebook.file, in: ebook.bookID, at: $0) }
            guard !Task.isCancelled else { return }
            reader = opened
            search = EbookSearch(book)
        } catch {
            if !Task.isCancelled { problem = error as? Ebook.Problem ?? .damaged }
        }
    }
}

/// The pages, and where they are at their foot.
private struct EbookSpread: View {
    let reader: EbookReader
    @Binding var panel: EbookPanel?

    var body: some View {
        VStack(spacing: 0) {
            EbookPages(reader: reader)
                .opacity(reader.isReady ? 1 : 0)
                .animation(reader.isReady ? .easeOut(duration: 0.15) : nil, value: reader.isReady)
                // Beside the text settings the pages stay bright, and a tap on them closes those.
                .overlay { if panel != nil { Color.clear.contentShape(.rect).onTapGesture { panel = nil }.accessibilityHidden(true) } }
            foot
        }
        .background { keys }
    }

    private var foot: some View {
        HStack(spacing: 12) {
            Text(reader.line).opacity(reader.isReady ? 1 : 0)
            Spacer(minLength: 0)
            if !reader.waysBack.isEmpty {
                Button("Back", systemImage: "arrow.uturn.backward") { reader.goBack() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .accessibilityHint("Goes to where the link was")
                    // No higher for it, or the pages would be laid out anew.
                    .padding(.vertical, -14)
            }
            Text("\(reader.percent)%").accessibilityLabel("\(reader.percent)% of the book")
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(.horizontal, reader.margin)
        .padding(.vertical, 8)
        .accessibilityElement(children: reader.waysBack.isEmpty ? .combine : .contain)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: reader.next()
            case .decrement: reader.previous()
            @unknown default: break
            }
        }
        .accessibilityAction(named: "Next Page") { reader.next() }
        .accessibilityAction(named: "Previous Page") { reader.previous() }
    }

    /// The arrow keys, on a Mac and on a keyboard with an iPad. Not while something lies over the pages: they are for that then.
    private var keys: some View {
        Group {
            Button("Next Page") { reader.next() }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Previous Page") { reader.previous() }.keyboardShortcut(.leftArrow, modifiers: [])
        }
        .disabled(panel != nil)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

private extension View {
    /// The bar and the small player go with the pages: light around paper, dark around dark ones. `preferredColorScheme` would not
    /// do, as it stays at what it was once it is to follow the system again.
    func mode(_ pages: EbookSettings.Pages) -> some View { background { ModeSetter(pages: pages).accessibilityHidden(true) } }
}

#if os(iOS)
private struct ModeSetter: UIViewRepresentable {
    let pages: EbookSettings.Pages

    func makeUIView(context: Context) -> ModeView { ModeView() }
    func updateUIView(_ view: ModeView, context: Context) { view.pages = pages }

    final class ModeView: UIView {
        var pages = EbookSettings.Pages.automatic { didSet { set() } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            set()
        }

        /// On all that was opened with it, and nothing under that.
        private func set() {
            guard window != nil else { return }
            var top = sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
            while let parent = top?.parent { top = parent }
            top?.overrideUserInterfaceStyle = switch pages {
            case .automatic: .unspecified
            case .paper: .light
            case .dark: .dark
            }
        }
    }
}
#else
private struct ModeSetter: NSViewRepresentable {
    let pages: EbookSettings.Pages

    func makeNSView(context: Context) -> ModeView { ModeView() }
    func updateNSView(_ view: ModeView, context: Context) { view.pages = pages }

    final class ModeView: NSView {
        var pages = EbookSettings.Pages.automatic { didSet { set() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            set()
        }

        private func set() {
            window?.appearance = switch pages {
            case .automatic: nil
            case .paper: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }
}
#endif
