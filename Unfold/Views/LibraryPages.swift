import SwiftUI
import UnfoldKit

// The iPhone's and iPad's way to the lists. The Mac has its sidebar and toolbar for it (`MacLibraryView`).
#if os(iOS)
/// The whole library on one page: the books, with what is being heard, the search and a box for each list above
/// them. Scrolled down, search and boxes become one line on top. A list opens on top of it, with that line too
/// (`LibraryTopPage`). Beside the player only the other books in progress are there.
struct LibraryPages: View {
    let tools: LibraryTools
    @Bindable var navigation: Navigation
    let isBesidePage: Bool
    /// What is open beside the page.
    let chosen: LibraryStop?
    @Environment(AppModel.self) private var app
    @State private var sign = SyncModel.Sign.allThere
    @State private var isSignLeaving = false
    @State private var showsSync = false
    @State private var isCustomizing = false

    var body: some View {
        BooksPage(tools: tools, navigation: navigation, isBesidePage: isBesidePage, chosen: chosen) {
            LibraryHead(tools: tools, navigation: navigation, sign: sign, isSignLeaving: isSignLeaving, showsSync: $showsSync, isCustomizing: $isCustomizing)
        }
        // What the button on the page above it is called: a book's names the library. Its own title scrolls away with it.
        .navigationTitle(navigation.libraryTop == nil ? tools.library.current?.name ?? "Library" : "Back")
        .toolbar(.hidden, for: .navigationBar)
        .background { SyncWatch(library: tools.library, shown: $sign, isLeaving: $isSignLeaving) }
        // For the number on their box: the server has no shorter answer.
        .task(id: tools.library.current?.id) {
            if navigation.lists[.lists], tools.browse.lists == nil { await tools.browse.loadLists() }
        }
        // The same, and again when there are other books or the box is back.
        .task(id: navigation.lists[.ebooks] ? tools.library.books : []) {
            if navigation.lists[.ebooks], !tools.browse.areEbooksUpToDate { await tools.browse.loadEbooks() }
        }
        // Not on the sign, which may go while the sheet is open.
        .sheet(isPresented: $showsSync) {
            if let sync = app.sync { SyncSheet(sync: sync, library: tools.library, client: tools.client) }
        }
        .sheet(isPresented: $isCustomizing) { CustomizeLists(navigation: navigation) }
    }
}

/// A list of the Library or its search, one step from the main page: the system's Back, its swipe and a tap on the tab go there.
struct LibraryTopPage: View {
    let tools: LibraryTools
    let navigation: Navigation
    let isWide: Bool
    /// What is open beside the page.
    let chosen: LibraryStop?
    /// What it shows while it slides away.
    @State private var last: Navigation.LibraryTop
    /// A closed Duo held upright has Back at its side, under the clock: nothing is left in the bar, and the line takes its place.
    private var isBarAtSide: Bool { hasRoomAtSide && !isWide && height == .regular }
    @State private var hasRoomAtSide = false
    @Environment(\.verticalSizeClass) private var height

    init(tools: LibraryTools, navigation: Navigation, isWide: Bool, chosen: LibraryStop?) {
        self.tools = tools
        self.navigation = navigation
        self.isWide = isWide
        self.chosen = chosen
        _last = State(initialValue: navigation.libraryTop ?? .list(.books))
    }

    var body: some View {
        Group {
            switch navigation.libraryTop ?? last {
            case .search: SearchView(browse: tools.browse, tools: tools, stops: navigation.libraryPath) { navigation.isSearching = false }
            case .list(let page):
                // Not a bar over the page: with one the system hid the line and the top of the page behind its blur.
                VStack(spacing: 0) {
                    ListLine(navigation: navigation)
                    LibraryListPage(page: page, tools: tools, navigation: navigation, chosen: chosen)
                }
            }
        }
        .onChange(of: navigation.libraryTop) { _, now in if let now { last = now } }
        .ignoresSafeArea(.container, edges: isBarAtSide ? .top : [])
        // Nothing that this or the keyboard changes: the page would never come to rest.
        .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.trailing > $0.safeAreaInsets.leading + 30 } action: { hasRoomAtSide = $0 }
        // The line says which list it is.
        .navigationTitle("")
        .inlineTitle()
        .toolbarBackgroundVisibility(isBarAtSide ? .hidden : .automatic, for: .navigationBar)
    }
}

/// The name of the library with the button for its lists, and the sync sign while there is something to say.
private struct LibraryHead: View {
    let tools: LibraryTools
    let navigation: Navigation
    let sign: SyncModel.Sign
    let isSignLeaving: Bool
    @Binding var showsSync: Bool
    @Binding var isCustomizing: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type

    private var library: LibraryModel { tools.library }

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            title.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                if sign != .allThere {
                    SyncSign(sign: sign, isLeaving: isSignLeaving, library: library, hasWords: !type.isAccessibilitySize) {
                        showsSync = true
                        Task { await app.trySyncAgain() }
                    }
                }
                Button { isCustomizing = true } label: {
                    Label("Customize Lists", systemImage: "slider.horizontal.3").frame(width: 44, height: 44).contentShape(.circle)
                }
                .onGlass(in: .circle)
            }
            // The title gives way, not the words on the sign.
            .fixedSize()
        }
    }

    /// With more than one library its name is the way to the others.
    @ViewBuilder private var title: some View {
        let name = Text(library.current?.name ?? "Library").font(.largeTitle.bold())
        if library.libraries.count > 1 {
            LibraryMenu(library: library, navigation: navigation) {
                HStack(spacing: 6) {
                    name.lineLimit(1).minimumScaleFactor(0.5)
                    Image(systemName: "chevron.down").font(.headline).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
        } else {
            name.lineLimit(1).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader)
        }
    }
}

private extension View {
    /// Buttons of symbols, on glass as those of a bar.
    func onGlass(in shape: some Shape) -> some View {
        labelStyle(.iconOnly)
            .font(.title3)
            .foregroundStyle(.primary)
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .glassEffect(.regular.interactive(), in: shape)
    }
}

/// How the books are shown, which of them and in what order.
private struct BooksButtons: View {
    let library: LibraryModel
    let navigation: Navigation

    var body: some View {
        HStack(spacing: 0) {
            LayoutButton(layout: Bindable(navigation.layouts)[.books]).frame(width: 46, height: 44).contentShape(.rect)
            Menu {
                FilterChoices(library: library)
            } label: {
                Label("Filter and Sort", systemImage: "line.3.horizontal.decrease")
                    .foregroundStyle(library.filter == .all ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                    .frame(width: 46, height: 44)
                    .contentShape(.rect)
            }
        }
        .onGlass(in: .capsule)
    }
}

/// Looks like the field it opens.
private struct SearchBox: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                Text(SearchView.prompt).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.secondary)
            .searchFieldShape()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search")
        .accessibilityHint(SearchView.prompt)
    }
}

/// A box for each list, with how many there are in it. Two columns, and one for the largest text.
private struct ListBoxes: View {
    let navigation: Navigation
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: type.isAccessibilitySize ? 1 : 2), spacing: 10) {
            ForEach(navigation.lists.shown, id: \.self) { list in
                Button { navigation.go(to: list) } label: {
                    HStack(spacing: 6) {
                        Text(list.title).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                        if let count = list.count(in: app) { Text("\(count)").foregroundStyle(.secondary).monospacedDigit() }
                        Image(systemName: "chevron.forward").font(.caption2.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14))
                    .contentShape(.rect(cornerRadius: 14))
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .contextMenu { Button("Hide \(list.title)", systemImage: "eye.slash") { withAnimation { navigation.lists[list] = false } } }
            }
        }
    }
}

/// The search and the lists as one line on top, which slides sideways where it doesn't fit.
private struct ListLine: View {
    static let height: CGFloat = 48
    let navigation: Navigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button("Search", systemImage: "magnifyingglass") { navigation.isSearching = true }
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.medium))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .padding(.leading, 6)
                ScrollViewReader { line in
                    ScrollView(.horizontal) {
                        HStack(spacing: 20) {
                            ForEach(words, id: \.self) { word($0) }
                        }
                    }
                    .contentMargins(.leading, 8, for: .scrollContent)
                    .contentMargins(.trailing, 24, for: .scrollContent)
                    .scrollIndicators(.hidden)
                    // The words go under the edge softly: there are more.
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(.background).frame(width: 24).mask {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        }
                        .allowsHitTesting(false)
                    }
                    // It would go on into the margin where the system puts the tabs at the side. It ends where the covers do.
                    .clipped()
                    .padding(.trailing)
                    // Not `scrollTo` as it appears: a page that slides in does nothing of it yet.
                    .defaultScrollAnchor(UnitPoint(x: share, y: 0.5), for: .initialOffset)
                    // The room at a Duo's side is taken from it later.
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in line.scrollTo(navigation.libraryPage, anchor: .center) }
                    .onChange(of: navigation.libraryPage) { _, page in
                        withAnimation(reduceMotion ? nil : .smooth) { line.scrollTo(page, anchor: .center) }
                    }
                }
            }
            Divider().padding(.horizontal)
        }
        .buttonStyle(.plain)
        .background { Rectangle().fill(.background).ignoresSafeArea(edges: .top) }
        .sensoryFeedback(.selection, trigger: navigation.libraryPage)
    }

    private var words: [BookLayouts.Screen] { [.books] + navigation.lists.shown }

    /// How far along the line the chosen word is, from 0 to 1.
    private var share: Double { Double(words.firstIndex(of: navigation.libraryPage) ?? 0) / Double(max(1, words.count - 1)) }

    private func word(_ page: BookLayouts.Screen) -> some View {
        let isChosen = page == navigation.libraryPage
        return Button { navigation.go(to: page) } label: {
            Text(page.title)
                .font(.headline)
                .fixedSize()
                .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(minHeight: Self.height - 1)
                .overlay(alignment: .bottom) { if isChosen { Capsule().fill(.tint).frame(height: 3) } }
                .contentShape(.rect)
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .id(page)
    }
}

/// Every book, or those the menu picks, under everything else there is on the page.
private struct BooksPage<Head: View>: View {
    let tools: LibraryTools
    let navigation: Navigation
    let isBesidePage: Bool
    let chosen: LibraryStop?
    @ViewBuilder let head: Head
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Search and boxes went up out of sight, and are the line on top.
    @State private var isFlat = false

    private var hasBooks: Bool { !tools.browse.books.isEmpty }

    var body: some View {
        BooksWall(tools: tools, navigation: navigation, chosen: chosen) {
            VStack(alignment: .leading, spacing: 12) {
                head
                SignInNotice(library: tools.library)
            }
            .padding(.horizontal)
            if !isBesidePage { CurrentBooks(tools: tools, navigation: navigation) }
            if hasBooks {
                VStack(spacing: 10) {
                    SearchBox { navigation.isSearching = true }
                    ListBoxes(navigation: navigation)
                }
                .padding(.horizontal)
                .onGeometryChange(for: Bool.self) { [height = ListLine.height] in $0.frame(in: .named("books")).maxY < height } action: { isFlat = $0 }
                if isBesidePage { AlsoStarted(tools: tools) }
            }
        } buttons: {
            BooksButtons(library: tools.library, navigation: navigation)
        }
        .coordinateSpace(.named("books"))
        // Before the line: it scrolls too, and with a refresh of its own its words were gone under a status bar.
        .refreshable { await tools.library.load() }
        .overlay(alignment: .top) {
            if isFlat, hasBooks { ListLine(navigation: navigation).transition(.opacity) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isFlat)
    }
}
#endif

/// The way to the server's other libraries.
struct LibraryMenu<Name: View>: View {
    let library: LibraryModel
    let navigation: Navigation
    @ViewBuilder let name: Name

    var body: some View {
        Menu {
            Picker("Library", selection: Binding(get: { library.current?.id }, set: choose)) {
                ForEach(library.libraries) { Text($0.name).tag(Optional($0.id)) }
            }
        } label: {
            name
        }
    }

    private func choose(_ id: String?) {
        guard let choice = library.libraries.first(where: { $0.id == id }), choice != library.current else { return }
        navigation.libraryPath = []
        Task { await library.choose(choice) }
    }
}

/// Which books are shown and in what order, for a menu.
struct FilterChoices: View {
    let library: LibraryModel

    var body: some View {
        // No pickers: a menu leaves out the name over those.
        Section("Show") {
            ForEach(ProgressFilter.allCases, id: \.self) { choice in
                Toggle(choice.title, isOn: Binding { library.filter == choice } set: { _ in library.filter = choice })
            }
        }
        Section("Sort By") {
            ForEach(BookSort.allCases, id: \.self) { choice in
                Toggle(choice.title, isOn: Binding { library.sort == choice } set: { _ in library.sort = choice })
            }
        }
    }
}

/// The books with what they are and how many over them.
struct BooksWall<Above: View, Buttons: View>: View {
    let tools: LibraryTools
    let navigation: Navigation
    let chosen: LibraryStop?
    @ViewBuilder let above: Above
    @ViewBuilder let buttons: Buttons

    private var library: LibraryModel { tools.library }

    var body: some View {
        let _ = Redraws.count("BooksPage")
        let all = tools.browse.books, shown = library.arranged(all)
        LibraryWall(page: .books, things: shown, layout: navigation.layouts[.books], places: navigation.places) {
            VStack(alignment: .leading, spacing: 18) {
                above
                if all.isEmpty {
                    LibraryEmpty(library: library).frame(maxWidth: .infinity).padding(.top, 60)
                } else {
                    heading(shown.count)
                    if shown.isEmpty {
                        ContentUnavailableView("No \(library.filter.title) Books", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
            }
            .padding(.top, 8)
        } row: { book in
            LibraryRow(book: book, isChosen: chosen == .book(book.id), tools: tools)
        } cell: { book in
            CoverCell(book: book, isChosen: chosen == .book(book.id), tools: tools)
        }
        .onChange(of: library.sort) { navigation.places.forget(.books) }
        .onChange(of: library.filter) { navigation.places.forget(.books) }
        .onChange(of: library.current?.id) { navigation.places.forget(.books) }
    }

    /// What the books below are, as the filter has them: a filter must be seen. With the buttons for them, under it where
    /// they don't fit beside it.
    private func heading(_ count: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title(count)
                Spacer(minLength: 0)
                allButtons
            }
            VStack(alignment: .leading, spacing: 8) {
                title(count)
                allButtons
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal)
        .padding(.top, 4)
    }

    private func title(_ count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if tools.browse.showsDownloadsOnly {
                MoreTitle("Downloads") { tools.open(.downloads) }
            } else {
                Text(library.filter == .all ? "All Books" : library.filter.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            }
            Text("\(count)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit().accessibilityLabel(bookCount(count))
        }
    }

    private var allButtons: some View {
        HStack(spacing: 12) {
            if library.filter != .all { Button("Show All") { library.filter = .all }.font(.subheadline).buttonStyle(.borderless) }
            buttons
        }
    }
}

/// The page of one list: on the iPhone under the line with all of them, on the Mac beside the sidebar.
struct LibraryListPage: View {
    let page: BookLayouts.Screen
    let tools: LibraryTools
    let navigation: Navigation
    /// What is open beside the page.
    let chosen: LibraryStop?

    var body: some View {
        switch page {
        case .books, .series, .authors, .narrators:
            ShelvesPage(page: page, tools: tools, navigation: navigation, chosen: chosen).refreshable { await tools.library.load() }
        case .ebooks:
            EbooksPage(tools: tools, navigation: navigation, chosen: chosen).refreshable {
                await tools.library.load()
                await tools.browse.loadEbooks()
            }
        case .lists:
            ListsPage(tools: tools, navigation: navigation, chosen: chosen).refreshable {
                await tools.library.load()
                await tools.browse.loadLists()
            }
        case .new: NewPage(tools: tools, navigation: navigation, chosen: chosen).refreshable { await tools.library.load() }
        case .upNext: UpNextPage(tools: tools)
        case .downloads: DownloadsView(tools: tools)
        case .bookmarks: BookmarksPage(tools: tools)
        }
    }
}

extension BookLayouts.Screen {
    var title: String {
        switch self {
        case .books: "Books"
        case .series: "Series"
        case .authors: "Authors"
        case .narrators: "Narrators"
        case .ebooks: "Ebooks"
        case .lists: "Lists"
        case .new: "New"
        case .upNext: PlayerPanel.upNext.title
        case .downloads: "Downloads"
        case .bookmarks: "Bookmarks"
        }
    }

    var symbol: String {
        switch self {
        case .books: "book.closed"
        case .series: "books.vertical"
        case .authors: "person"
        case .narrators: "waveform"
        case .ebooks: "book"
        case .lists: "list.bullet.rectangle"
        case .new: "sparkles"
        case .upNext: PlayerPanel.upNext.symbol
        case .downloads: "arrow.down.circle"
        case .bookmarks: "bookmark"
        }
    }

    /// How many there are in it. Nil while nobody knows.
    @MainActor func count(in app: AppModel) -> Int? {
        guard let browse = app.browse, let library = app.library else { return nil }
        return switch self {
        // Bookmarks would need a request each time one is added in the player, and New is the latest of all there are.
        case .new, .bookmarks: nil
        case .books: library.books.isEmpty ? nil : library.books.count
        case .series: browse.isWorking ? nil : browse.series.count
        case .authors: browse.isWorking ? nil : browse.authors.count
        case .narrators: browse.isWorking ? nil : browse.narrators.count
        case .ebooks: browse.ebooks?.count
        case .lists: browse.lists?.count
        case .upNext: app.upNext?.books.count
        case .downloads: app.downloads.downloaded.count
        }
    }
}

/// Switches between list and covers.
struct LayoutButton: View {
    @Binding var layout: BookLayout

    var body: some View {
        Button(layout == .list ? "Show as Covers" : "Show as List", systemImage: layout == .list ? "square.grid.2x2" : "list.bullet") {
            layout = layout == .list ? .grid : .list
        }
    }
}

/// One of a few choices above a page.
struct Chip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    init(_ title: String, isOn: Bool, action: @escaping () -> Void) {
        self.title = title
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(isOn ? Color("OnAccent") : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .capsule)
                .padding(.vertical, 5)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// What stands above and then the things, as a list or as a wall of covers. It comes back where it was
/// left, folded or not, and only draws what is on the screen.
struct LibraryWall<Thing: Identifiable, Top: View, Row: View, Cell: View>: View where Thing.ID == String {
    let page: BookLayouts.Screen
    let things: [Thing]
    let layout: BookLayout
    let places: ScrollPlaces
    @ViewBuilder let top: () -> Top
    @ViewBuilder let row: (Thing) -> Row
    @ViewBuilder let cell: (Thing) -> Cell
    #if os(macOS)
    @ScaledMetric(relativeTo: .footnote) private var scaled: CGFloat = 130
    private let gap: CGFloat = 22, rowGap: CGFloat = 24
    #else
    @ScaledMetric(relativeTo: .footnote) private var scaled: CGFloat = 104
    private let gap: CGFloat = 14, rowGap: CGFloat = 16
    #endif
    @Environment(\.dynamicTypeSize) private var type
    /// Very large text gets one column on a phone: in two its words are cut.
    private var cover: CGFloat { type.isAccessibilitySize ? 240 : min(scaled, 160) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                top()
                Group {
                    switch layout {
                    case .list:
                        LazyVStack(spacing: 0) {
                            ForEach(things) { thing in
                                VStack(spacing: 0) {
                                    row(thing)
                                    Divider()
                                }
                            }
                        }
                        .scrollTargetLayout()
                    case .grid:
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: cover), spacing: gap, alignment: .top)], spacing: rowGap) {
                            ForEach(things) { cell($0) }
                        }
                        .scrollTargetLayout()
                    }
                }
                .padding(.horizontal)
            }
            .padding(.bottom)
        }
        .scrollPosition(id: places.binding(page, first: things.first?.id), anchor: .top)
    }
}

/// Above a list: how to sort it, and list or covers, which the Mac has in its toolbar.
private struct ListChoices<Chips: View>: View {
    let page: BookLayouts.Screen
    let navigation: Navigation
    @ViewBuilder let chips: Chips

    var body: some View {
        HStack(spacing: 8) {
            chips
            Spacer(minLength: 0)
            #if os(iOS)
            LayoutButton(layout: Bindable(navigation.layouts)[page])
                .labelStyle(.iconOnly).font(.title3).buttonStyle(.plain).frame(width: 44, height: 44).contentShape(.rect)
            #endif
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }
}

/// The books added last, the newest first.
private struct NewPage: View {
    let tools: LibraryTools
    let navigation: Navigation
    let chosen: LibraryStop?

    var body: some View {
        let books = tools.browse.newest
        LibraryWall(page: .new, things: books, layout: navigation.layouts[.new], places: navigation.places) {
            ListChoices(page: .new, navigation: navigation) {}
        } row: { book in
            LibraryRow(book: book, isChosen: chosen == .book(book.id), tools: tools)
        } cell: { book in
            CoverCell(book: book, isChosen: chosen == .book(book.id), tools: tools)
        }
        .overlay { if books.isEmpty { LibraryEmpty(library: tools.library) } }
    }
}

/// The books that come with a PDF or an ebook, by title. What there is to read is on the page of each.
private struct EbooksPage: View {
    let tools: LibraryTools
    let navigation: Navigation
    let chosen: LibraryStop?

    private var browse: BrowseModel { tools.browse }

    var body: some View {
        let books = browse.ebooks
        LibraryWall(page: .ebooks, things: books ?? [], layout: navigation.layouts[.ebooks], places: navigation.places) {
            ListChoices(page: .ebooks, navigation: navigation) {
                if let error = browse.ebooksError, books != nil, !browse.showsDownloadsOnly {
                    Label(error.message, systemImage: "wifi.exclamationmark").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } row: { book in
            LibraryRow(book: book, isChosen: chosen == .book(book.id), tools: tools)
        } cell: { book in
            CoverCell(book: book, isChosen: chosen == .book(book.id), tools: tools)
        }
        .overlay {
            if tools.library.books.isEmpty, !browse.showsDownloadsOnly {
                LibraryEmpty(library: tools.library)
            } else if let books {
                if books.isEmpty {
                    ContentUnavailableView("No Ebooks", systemImage: BookLayouts.Screen.ebooks.symbol,
                                           description: Text("Books that come with a PDF or an ebook show up here."))
                }
            } else if let error = browse.ebooksError {
                ContentUnavailableView {
                    Label("Can't Load Ebooks", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error.message)
                } actions: {
                    Button("Try Again") { Task { await browse.loadEbooks() } }
                }
            } else {
                ProgressView()
            }
        }
        .task(id: tools.library.books) { await browse.loadEbooks() }
    }
}

/// The series, authors or narrators.
private struct ShelvesPage: View {
    let page: BookLayouts.Screen
    let tools: LibraryTools
    let navigation: Navigation
    let chosen: LibraryStop?

    private var browse: BrowseModel { tools.browse }

    private var shelves: [Shelf] {
        switch page {
        case .series: browse.series
        case .authors: browse.authors
        default: browse.narrators
        }
    }

    var body: some View {
        let shelves = shelves
        LibraryWall(page: page, things: shelves, layout: navigation.layouts[page], places: navigation.places) {
            ListChoices(page: page, navigation: navigation) {
                ForEach(ShelfOrder.allCases, id: \.self) { order in
                    Chip(order.title, isOn: browse.order == order) {
                        for page in [BookLayouts.Screen.series, .authors, .narrators] { navigation.places.forget(page) }
                        browse.order = order
                    }
                }
            }
        } row: { shelf in
            ShelfRow(picture: ShelfPicture(shelf: shelf, client: tools.client, size: 56), name: shelf.name, detail: bookCount(shelf.count),
                     isChosen: chosen == .shelf(shelf.id)) { tools.open(.shelf(shelf.id)) }
        } cell: { shelf in
            ShelfCell(name: shelf.name, detail: bookCount(shelf.count), isRound: page == .authors, isChosen: chosen == .shelf(shelf.id)) {
                ShelfPicture(shelf: shelf, client: tools.client, size: $0)
            } open: { tools.open(.shelf(shelf.id)) }
        }
        .id("\(page) \(browse.order) \(tools.library.current?.id ?? "")")
        .overlay {
            if !shelves.isEmpty {
                EmptyView()
            } else if tools.library.books.isEmpty, !browse.showsDownloadsOnly {
                LibraryEmpty(library: tools.library)
            } else if browse.isWorking {
                ProgressView()
            } else {
                ContentUnavailableView("No \(page.title)", systemImage: "books.vertical",
                                       description: Text("The books in this library don't name any."))
            }
        }
    }
}

/// A series, person or list on a wall.
private struct ShelfCell<Picture: View>: View {
    let name: String
    let detail: String
    let isRound: Bool
    let isChosen: Bool
    @ViewBuilder let picture: (CGFloat) -> Picture
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    #if os(macOS)
    private static var nameFont: Font { .headline }
    private static var detailFont: Font { .subheadline }
    #else
    private static var nameFont: Font { .footnote.weight(.medium) }
    private static var detailFont: Font { .caption }
    #endif

    var body: some View {
        Button(action: open) {
            VStack(alignment: isRound ? .center : .leading, spacing: 6) {
                Square(content: picture)
                    .overlay {
                        if isChosen { RoundedRectangle(cornerRadius: isRound ? 500 : 12).stroke(.tint, lineWidth: 3) }
                    }
                VStack(alignment: isRound ? .center : .leading, spacing: 1) {
                    Text(name).font(Self.nameFont).lineLimit(type.isAccessibilitySize ? 5 : 2)
                    Text(detail).font(Self.detailFont).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(isRound ? .center : .leading)
            }
            .frame(maxWidth: .infinity, alignment: isRound ? .center : .leading)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The listener's own lists, then the collections of the server.
private struct ListsPage: View {
    let tools: LibraryTools
    let navigation: Navigation
    let chosen: LibraryStop?

    private var browse: BrowseModel { tools.browse }

    var body: some View {
        let lists = browse.lists
        LibraryWall(page: .lists, things: lists ?? [], layout: navigation.layouts[.lists], places: navigation.places) {
            ListChoices(page: .lists, navigation: navigation) {
                if let error = browse.listsError, lists != nil {
                    Label(error.message, systemImage: "wifi.exclamationmark").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } row: { list in
            ShelfRow(picture: ShelfPicture(covers: list.covers, client: tools.client, size: 56), name: list.name, detail: list.detail,
                     isChosen: chosen == .list(list.id)) { tools.open(.list(list.id)) }
        } cell: { list in
            ShelfCell(name: list.name, detail: list.detail, isRound: false, isChosen: chosen == .list(list.id)) {
                ShelfPicture(covers: list.covers, client: tools.client, size: $0)
            } open: { tools.open(.list(list.id)) }
        }
        .overlay {
            if let lists {
                if lists.isEmpty {
                    ContentUnavailableView("No Lists", systemImage: "list.bullet.rectangle",
                                           description: Text("Playlists of yours and collections on your server show up here."))
                }
            } else if let error = browse.listsError ?? (tools.library.couldNotLoad ? tools.library.error : nil) {
                ContentUnavailableView {
                    Label("Can't Load Lists", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error.message)
                } actions: {
                    Button("Try Again") { Task { await browse.loadLists() } }
                }
            } else {
                ProgressView()
            }
        }
        .task(id: tools.library.current?.id) { await browse.loadLists() }
    }
}

extension BookList {
    var detail: String { "\(kind == .playlist ? "Your list" : "Collection") · \(bookCount(books.count))" }
    /// The first three books that have one.
    var covers: [BookSummary] { Array(books.lazy.filter(\.hasCover).prefix(3)) }
}

/// What a screen of books shows while there are none: loading, what went wrong, or an empty library.
struct LibraryEmpty: View {
    @Environment(AppModel.self) private var app
    let library: LibraryModel

    var body: some View {
        if !library.books.isEmpty || library.standsIn(for: app.downloads.downloaded) {
            EmptyView()
        } else if library.isLoading {
            ProgressView("Loading your library")
        } else if let error = library.error {
            ContentUnavailableView {
                Label("Can't Load Books", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error.message)
            } actions: {
                Group {
                    if app.signInNeeded {
                        Button("Sign In") { app.isAskingToSignIn = true }
                    } else {
                        Button("Try Again") { Task { await library.load() } }
                    }
                }
                .onAccent()
                .buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView("No Books Yet", systemImage: "books.vertical",
                                   description: Text("Books added to this library on your server show up here."))
        }
    }
}
