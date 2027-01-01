import SwiftUI
import UnfoldKit

/// Whatever was opened from the Library, Stats or a search.
struct LibraryStopPage: View {
    let stop: LibraryStop
    let tools: LibraryTools
    /// What it stands on.
    @Binding var path: [LibraryStop]
    let openPlayer: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        switch stop {
        case .downloads: DownloadsView(tools: tools).navigationTitle("Downloads")
        case .upNext:
            UpNextPage(tools: tools)
                .navigationTitle(PlayerPanel.upNext.title)
                .inlineTitle()
        case .discover: DiscoverPage(tools: tools)
        case .stats: if let stats = app.stats { StatsView(client: tools.client, library: tools.library, model: stats) { tools.open(.book($0)) } }
        case .finishedBooks: if let stats = app.stats { FinishedBooksPage(client: tools.client, library: tools.library, model: stats) { tools.open(.book($0)) } }
        case .book(let id):
            BookView(bookID: id, player: tools.player, client: tools.client, openPlayer: openPlayer).id(id)
                .windowTitle(app.title(of: id) ?? "")
                .environment(\.openSeries) { Navigation.goToSeries($0, in: &path) }
        case .shelf(let id):
            // As it is now: the library may load again while the page is open.
            if let shelf = tools.browse.shelf(id) {
                ShelfPage(shelf: shelf, tools: tools).windowTitle(shelf.name)
            } else {
                Gone(isWorking: tools.browse.isWorking)
            }
        case .list(let id):
            if let list = tools.browse.lists?.first(where: { $0.id == id }) {
                ListPage(list: list, tools: tools, openPlayer: openPlayer).windowTitle(list.name)
            } else {
                Gone(isWorking: tools.browse.isWorking)
            }
        }
    }
}

/// The player's list of what plays next, with a way to each book's page.
struct UpNextPage: View {
    let tools: LibraryTools
    @Environment(AppModel.self) private var app

    var body: some View {
        if let upNext = app.upNext {
            UpNextPanel(player: tools.player, upNext: upNext, client: tools.client, tools: tools).listStyle(.plain)
        }
    }
}

/// Books one below the other.
struct BookRows: View {
    let books: [BookSummary]
    let tools: LibraryTools

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(books) { book in
                    LibraryRow(book: book, tools: tools)
                    Divider()
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
    }
}

/// All of Discover, as a list.
struct DiscoverPage: View {
    let tools: LibraryTools
    @Environment(AppModel.self) private var app

    var body: some View {
        let books = app.discover?.books ?? []
        BookRows(books: books, tools: tools)
            .overlay { if books.isEmpty { ContentUnavailableView("No Books Here Now", systemImage: "binoculars") } }
            .navigationTitle("Discover")
            .inlineTitle()
    }
}

/// Every bookmark by book, the book marked last first. A tap plays from there.
struct BookmarksPage: View {
    let tools: LibraryTools

    private var browse: BrowseModel { tools.browse }

    var body: some View {
        let groups = browse.bookmarks ?? []
        List {
            if !groups.isEmpty, let error = browse.bookmarksError {
                Label(error.message, systemImage: "wifi.exclamationmark").font(.subheadline).frame(minHeight: 44).inLibraryList()
            }
            ForEach(groups) { group in
                Section {
                    LibraryRow(book: group.book, tools: tools).inLibraryList()
                    ForEach(group.bookmarks) { mark in
                        Button { Task { await tools.player.play(mark) } } label: {
                            TimedRow(seconds: mark.time) { Text(mark.title) }.padding(.vertical, 11).frame(minHeight: 44).contentShape(.rect)
                        }
                        .rowButton()
                        .inLibraryList()
                        .tint(.primary)
                        .accessibilityHint("Plays from here")
                    }
                }
            }
        }
        .fillsLate(isEmpty: groups.isEmpty)
        .listStyle(.plain)
        .overlay {
            if groups.isEmpty {
                if let error = browse.bookmarksError {
                    CantLoad(title: "Can't Load Bookmarks", error: error) { await browse.loadBookmarks() }
                } else if browse.bookmarks == nil {
                    ProgressView()
                } else {
                    ContentUnavailableView("No Bookmarks Yet", systemImage: "bookmark",
                                           description: Text("Add one in the player, and it shows up here."))
                }
            }
        }
        .task { await browse.loadBookmarks() }
        .refreshable { await browse.loadBookmarks() }
    }
}

private struct Gone: View {
    let isWorking: Bool

    var body: some View {
        if isWorking {
            ProgressView()
        } else {
            ContentUnavailableView("Not in This Library", systemImage: "books.vertical")
        }
    }
}

/// The top of a page about more than one book.
private struct PageHead<Picture: View, Action: View>: View {
    let name: String
    let detail: String
    @ViewBuilder let picture: (CGFloat) -> Picture
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: 8) {
            picture(160).padding(.bottom, 6)
            Text(name).font(.title2.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            action()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical)
    }
}

/// A series in its order with one button, or an author's or narrator's books by series.
private struct ShelfPage: View {
    let shelf: Shelf
    let tools: LibraryTools
    @Environment(Navigation.self) private var navigation

    var body: some View {
        let isOfOne = shelf.authorLines.count < 2
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if shelf.kind == .series {
                    SeriesHead(shelf: shelf, tools: tools, place: navigation.strip(of: shelf.id))
                } else {
                    PageHead(name: shelf.name, detail: detail) { ShelfPicture(shelf: shelf, client: tools.client, size: $0) } action: {}
                }
                ForEach(shelf.groups) { group in
                    if shelf.kind != .series { heading(group) }
                    ForEach(group.entries) { entry in
                        LibraryRow(book: entry.book, number: number(entry, in: group), showsAuthor: !isOfOne,
                                   narrator: shelf.kind == .narrator ? .nowhere : isOfOne && group.series != nil ? .afterNumber : .ownLine, tools: tools)
                        Divider()
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .inlineTitle()
    }

    /// Of an author or narrator.
    private var detail: String {
        let series = shelf.groups.count { $0.series != nil }
        return bookCount(shelf.count) + (series == 0 ? "" : " · \(series) series")
    }

    private func number(_ entry: Shelf.Entry, in group: Shelf.Group) -> String? {
        guard let number = entry.number else { return group.series == nil ? entry.series : nil }
        // Among the others it says which series it is alone of.
        return group.series == nil ? entry.series.map { "\($0) · Book \(number)" } : "Book \(number)"
    }

    @ViewBuilder private func heading(_ group: Shelf.Group) -> some View {
        if let series = group.series {
            Button { tools.open(.shelf(Shelf.id(.series, series))) } label: {
                HStack {
                    Text(series).font(.title3.bold()).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .padding(.top, 20)
                .padding(.bottom, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
        } else if shelf.groups.count > 1 {
            Text("Other Books").font(.title3.bold()).padding(.top, 20).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
        }
    }
}

/// A series above its books: what it is, its covers as a folded strip, how far it was heard, and the
/// line that goes on with it.
private struct SeriesHead: View {
    let shelf: Shelf
    let tools: LibraryTools
    let place: StripPlace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(shelf.name).font(.title.bold()).accessibilityAddTraits(.isHeader)
            SeriesFacts(shelf: shelf, library: tools.library).padding(.top, 2)
            SeriesStrip(shelf: shelf, tools: tools, place: place).padding(.top, 16)
            SeriesProgress(shelf: shelf, library: tools.library, place: place).padding(.top, 12)
            SeriesButton(shelf: shelf, tools: tools)
            BooksHeading(shelf: shelf, tools: tools).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A view of its own: it follows the places.
private struct SeriesFacts: View {
    let shelf: Shelf
    let library: LibraryModel

    var body: some View {
        Text(shelf.facts(in: library.progress)).font(.subheadline).foregroundStyle(.secondary)
    }
}

/// A line with a piece for every book, as long as the book is and filled as far as it was heard, with a mark
/// under the book that lies open in the strip. Under it the times, or the open book while that is not the one
/// the button plays. A tap or a finger along the line slides the strip. A view of its own: it follows the places.
private struct SeriesProgress: View {
    let shelf: Shelf
    let library: LibraryModel
    let place: StripPlace
    @Environment(\.accent) private var accent

    var body: some View {
        let sum = shelf.figures(in: library.progress, speed: library.speed), pieces = shelf.pieces(in: library.progress)
        let next = shelf.nextIndex(in: library.progress), open = min(place.open ?? next, shelf.count - 1)
        VStack(alignment: .leading, spacing: 3) {
            Canvas { context, size in
                for (index, (piece, span)) in zip(pieces, Shelf.spans(of: pieces, width: size.width)).enumerated() {
                    let place = CGRect(x: span.x, y: 0, width: span.width, height: 12)
                    var book = context
                    book.clip(to: Path(roundedRect: place, cornerRadius: min(3, span.width / 2)))
                    book.fill(Path(place), with: .style(.quaternary))
                    book.fill(Path(CGRect(x: span.x, y: 0, width: span.width * piece.heard, height: 12)), with: .color(accent))
                    if index == open {
                        let mark = CGRect(x: span.x, y: 15, width: span.width, height: 3).insetBy(dx: min(0, (span.width - 6) / 2), dy: 0)
                        context.fill(Path(roundedRect: mark, cornerRadius: 1.5), with: .color(.primary))
                    }
                }
            }
            .frame(height: 18)
            .overlay {
                GeometryReader { line in
                    let spans = Shelf.spans(of: pieces, width: line.size.width)
                    // As high as a finger needs, over what can't be tapped.
                    AlongTheLine { place.go(to: Shelf.place(at: $0, on: spans), glides: false) } ended: {
                        place.go(to: Shelf.place(at: $0, on: spans).rounded(), glides: true)
                    }
                    .frame(height: 44).offset(y: -12)
                }
            }
            words(sum, open: open, isNext: open == next)
            if sum.length > 0, sum.withoutLength > 0 { Text("The times leave out \(bookCount(sum.withoutLength)) of unknown length.") }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue(sum.spoken(of: shelf.count)
            + (sum.length > 0 && sum.withoutLength > 0 ? ". The times leave out \(bookCount(sum.withoutLength)) of unknown length." : ""))
    }

    /// The open book takes the room the times have, so that nothing below moves while the strip slides.
    @ViewBuilder private func words(_ sum: Shelf.Figures, open: Int, isNext: Bool) -> some View {
        let hasTimes = sum.length > 0, showsBook = open >= 0 && !(isNext && hasTimes)
        pair(hasTimes ? "\(DurationText.length(sum.listened)) listened" : " ", sum.left > 0 ? "\(DurationText.length(sum.left)) left" : " ")
            .opacity(showsBook ? 0 : 1)
            .overlay(alignment: .topLeading) {
                if showsBook {
                    let entry = shelf.entries[open], name = entry.book.title
                    let title = entry.number.map { "Book \($0) · \(name)" } ?? name
                    let state = library.progress[entry.id]?.isFinished == true ? "Finished" : library.leftText(for: entry.book)
                    // One below the other where the times are, the title whole where there is room.
                    ViewThatFits(in: .vertical) {
                        ForEach([nil, 1], id: \.self) { lines in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).lineLimit(lines)
                                Text(state).lineLimit(1)
                            }
                        }
                        HStack(spacing: 12) {
                            Text(title)
                            Spacer(minLength: 0)
                            Text(state).layoutPriority(1)
                        }
                        .lineLimit(1)
                    }
                }
            }
    }

    private func pair(_ first: String, _ second: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(first)
                Spacer(minLength: 0)
                Text(second)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(first)
                Text(second)
            }
        }
    }
}

#if os(macOS)
/// The pointer held down along a line, or a click on it.
struct AlongTheLine: View {
    let moved: (CGFloat) -> Void
    let ended: (CGFloat) -> Void

    var body: some View {
        Color.clear.contentShape(.rect).gesture(DragGesture(minimumDistance: 0).onChanged { moved($0.location.x) }.onEnded { ended($0.location.x) })
    }
}
#else
/// A finger along a line, or a tap on it. Up and down still scroll the page, which a SwiftUI drag would stop.
struct AlongTheLine: UIViewRepresentable {
    let moved: (CGFloat) -> Void
    let ended: (CGFloat) -> Void

    init(moved: @escaping (CGFloat) -> Void, ended: @escaping (CGFloat) -> Void) {
        self.moved = moved
        self.ended = ended
    }

    func makeCoordinator() -> Hand { Hand() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(), hand = context.coordinator
        let drag = UIPanGestureRecognizer(target: hand, action: #selector(Hand.drag))
        drag.maximumNumberOfTouches = 1
        drag.delegate = hand
        view.addGestureRecognizer(drag)
        view.addGestureRecognizer(UITapGestureRecognizer(target: hand, action: #selector(Hand.tap)))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.line = self }

    @MainActor final class Hand: NSObject, UIGestureRecognizerDelegate {
        var line: AlongTheLine?

        @objc func drag(_ drag: UIPanGestureRecognizer) {
            let x = drag.location(in: drag.view).x
            switch drag.state {
            case .began, .changed: line?.moved(x)
            case .ended, .cancelled: line?.ended(x)
            default: break
            }
        }

        @objc func tap(_ tap: UITapGestureRecognizer) { line?.ended(tap.location(in: tap.view).x) }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let speed = (recognizer as? UIPanGestureRecognizer)?.velocity(in: recognizer.view) else { return true }
            return abs(speed.x) > abs(speed.y)
        }

        /// The swipe back from anywhere on the page waits for this one, and the one from the edge goes first.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            pages(recognizer).map { other === $0.interactiveContentPopGestureRecognizer } ?? false
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            pages(recognizer).map { other === $0.interactivePopGestureRecognizer } ?? false
        }

        private func pages(_ recognizer: UIGestureRecognizer) -> UINavigationController? {
            sequence(first: recognizer.view as UIResponder?, next: { $0?.next }).lazy.compactMap { $0 as? UIViewController }.first?.navigationController
        }
    }
}
#endif

/// One line that plays the next book of the series, whichever cover lies open in the strip. All of it is the
/// button. A view of its own: it follows the places.
private struct SeriesButton: View {
    let shelf: Shelf
    let tools: LibraryTools
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    @State private var asksAgain = false

    var body: some View {
        let places = tools.library.progress
        if let next = shelf.next(in: places) {
            let isPlaying = tools.player.session?.libraryItemId == next.book.id && tools.player.isPlaying
            let line = NextLine(next, place: places[next.book.id], speed: tools.library.speed(of: next.book.id), isPlaying: isPlaying)
            Button {
                switch line.tap {
                case .play: play(next.book)
                case .pause: Task { await tools.player.pause() }
                case .askFirst: asksAgain = true
                }
            } label: {
                HStack(spacing: 4) {
                    words(line).frame(maxWidth: .infinity, alignment: .leading)
                    // As in the rows below, and in one column with theirs.
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title)
                        .foregroundStyle(.tint)
                        .frame(minWidth: 44, minHeight: 44)
                }
                // Larger words fill the line's height and need air of their own.
                .padding(.vertical, type >= .xxLarge ? 6 : 0)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(line.spoken)
            .confirmationDialog("Listen to this series again?", isPresented: $asksAgain, titleVisibility: .visible) {
                Button("Listen Again") { play(next.book) }
            } message: {
                Text("“\(next.book.title)” starts from its beginning.")
            }
        }
    }

    /// The time goes under a title that leaves no room for it. Very large text gets the lines it needs.
    @ViewBuilder private func words(_ line: NextLine) -> some View {
        let title = Text("\(Text("\(line.word): ").foregroundStyle(.secondary))\(Text(line.title).fontWeight(.semibold))")
        let time = line.time ?? ""
        let below = VStack(alignment: .leading, spacing: 0) {
            title
            if !time.isEmpty { Text(time).font(.footnote).foregroundStyle(.secondary) }
        }
        Group {
            if type.isAccessibilitySize {
                below
            } else {
                ViewThatFits(in: .horizontal) {
                    time.isEmpty ? title : Text("\(title)\(Text(" · \(time)").foregroundStyle(.secondary))")
                    below
                }
                .lineLimit(1)
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .multilineTextAlignment(.leading)
    }

    private func play(_ book: BookSummary) { Task { await app.play(book.id) } }
}

/// "Books", and the button that asks for every one still to be heard and not on this device. A view of its
/// own: a download under way moves many times a second.
private struct BooksHeading: View {
    let shelf: Shelf
    let tools: LibraryTools
    @Environment(AppModel.self) private var app
    @State private var asks = false
    @State private var isAsking = false
    @State private var problem: String?

    var body: some View {
        let books = shelf.entries.map(\.book).filter(\.isPlayable)
        let rest = books.filter { app.downloads.canAsk(for: $0.id) && tools.library.progress[$0.id]?.isFinished != true }
        let coming = books.count { !app.downloads.canAsk(for: $0.id) && !app.downloads.isDownloaded($0.id) }
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    title
                    Spacer(minLength: 0)
                    button(rest)
                }
                VStack(alignment: .leading, spacing: 0) {
                    title
                    button(rest)
                }
            }
            if coming > 0 { Text("Downloading \(bookCount(coming))").font(.footnote).foregroundStyle(.secondary) }
            if let reason = rest.lazy.compactMap({ reason($0.id) }).first {
                Text(reason).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .alert("Couldn't Download All", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    /// As high as the button, so nothing moves when that goes. VoiceOver comes to the title first.
    private var title: some View {
        Text("Books").font(.title3.bold()).frame(minHeight: 44).accessibilityAddTraits(.isHeader).accessibilitySortPriority(1)
    }

    @ViewBuilder private func button(_ rest: [BookSummary]) -> some View {
        if !rest.isEmpty {
            Button { asks = true } label: {
                Label("Download the Rest (\(rest.count))", systemImage: "arrow.down.circle")
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .disabled(isAsking)
            .confirmationDialog("Download \(bookCount(rest.count))?", isPresented: $asks, titleVisibility: .visible) {
                Button("Download") { Task { await download(rest) } }
            } message: {
                Text("About \(DownloadsView.text(DownloadsModel.room(for: rest))) on this device.")
            }
        }
    }

    /// Why a book did not come.
    private func reason(_ id: String) -> String? {
        if case .failed(let reason) = app.downloads.state(of: id) { reason } else { nil }
    }

    private func download(_ books: [BookSummary]) async {
        isAsking = true
        do {
            try await app.downloads.download(books.map(\.id), client: tools.client)
        } catch {
            problem = SignInModel.message(for: error)
        }
        isAsking = false
    }
}

private struct BigButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).multilineTextAlignment(.center).onAccent().frame(maxWidth: 320)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding(.top, 6)
    }
}

/// A playlist or a collection. Played, its books go to Up Next from there on, and it stays as it is.
private struct ListPage: View {
    let list: BookList
    let tools: LibraryTools
    let openPlayer: () -> Void

    var body: some View {
        let ids = list.books.map(\.id)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PageHead(name: list.name, detail: list.detail) {
                    ShelfPicture(covers: list.covers, client: tools.client, size: $0)
                } action: {
                    ListButton(list: list, ids: ids, tools: tools, openPlayer: openPlayer)
                }
                ForEach(list.books) { book in
                    LibraryRow(book: book, list: ids, tools: tools)
                    Divider()
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .inlineTitle()
    }
}

private struct ListButton: View {
    let list: BookList
    let ids: [String]
    let tools: LibraryTools
    let openPlayer: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        if let book = list.next(in: tools.library.progress) {
            let isPlaying = tools.player.session?.libraryItemId == book.id && tools.player.isPlaying
            BigButton(title: isPlaying ? "Now Playing" : "Play") {
                if isPlaying { openPlayer() } else { Task { await app.play(book.id, from: ids) } }
            }
            Text("\(book.title) · \(tools.library.leftText(for: book))")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }
}
