import SwiftUI
import UnfoldKit

/// Books, Series, Authors, Narrators and Lists, with the switch between them.
struct LibraryPages: View {
    let tools: LibraryTools
    @Bindable var navigation: Navigation
    let isBesidePage: Bool
    /// What is open beside the page.
    let chosen: LibraryStop?

    private var page: BookLayouts.Screen { navigation.libraryPage }

    var body: some View {
        // Not a bar over the page: with one the system hid the switch and the top of the page behind its blur.
        VStack(spacing: 0) {
            PageSwitch(page: $navigation.libraryPage)
            switch page {
            case .series, .authors, .narrators: ShelvesPage(page: page, tools: tools, navigation: navigation, chosen: chosen)
            case .lists: ListsPage(tools: tools, navigation: navigation, chosen: chosen)
            case .books, .downloads: BooksPage(tools: tools, navigation: navigation, isBesidePage: isBesidePage, chosen: chosen)
            }
        }
        .navigationTitle(tools.library.current?.name ?? "Library")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbarTitleMenu {
            ForEach(tools.library.libraries) { choice in
                Button(choice.name) {
                    navigation.libraryPath = []
                    Task { await tools.library.choose(choice) }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Downloads", systemImage: "arrow.down.circle") { tools.open(.downloads) }
            }
            // Beside a page the bar has the button that puts the list away too. With a fifth thing in it the
            // library's name would be cut, so there Books has this one in its menu.
            if !isBesidePage || page != .books {
                ToolbarItem(placement: .topBarTrailing) { LayoutButton(layout: Bindable(navigation.layouts)[page]) }
            }
        }
        .refreshable {
            await tools.library.load()
            if page == .lists { await tools.browse.loadLists() }
        }
    }
}

/// The five pages, one tap each, in smaller type where the page is narrow. Very large text leaves room
/// for the one on the screen alone, and a menu has the others. A row that scrolls came out empty up here.
private struct PageSwitch: View {
    @Binding var page: BookLayouts.Screen

    var body: some View {
        ViewThatFits(in: .horizontal) {
            choices(.headline, spacing: 18)
            choices(.subheadline.weight(.semibold), spacing: 12)
            choices(.footnote.weight(.semibold), spacing: 9)
            Menu {
                Picker("Show", selection: $page) {
                    ForEach(Navigation.libraryPages, id: \.self) { Text($0.title).tag($0) }
                }
            } label: {
                Label(page.title, systemImage: "chevron.down").labelStyle(TitleThenIcon()).font(.headline)
            }
        }
        .padding(.horizontal)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
        .sensoryFeedback(.selection, trigger: page)
    }

    private func choices(_ font: Font, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(Navigation.libraryPages, id: \.self) { choice in
                Button { page = choice } label: {
                    Text(choice.title)
                        .font(font)
                        .fixedSize()
                        .foregroundStyle(choice == page ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(minHeight: 40)
                        .overlay(alignment: .bottom) {
                            if choice == page { Capsule().fill(.tint).frame(height: 3) }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(choice == page ? .isSelected : [])
            }
        }
    }
}

private struct TitleThenIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon.imageScale(.small)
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
        case .lists: "Lists"
        case .downloads: "Downloads"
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

/// A page's chips and then its things, as a list or as a wall of covers. It comes back where it was
/// left, folded or not, and only draws what is on the screen.
struct LibraryWall<Thing: Identifiable, Chips: View, Row: View, Cell: View>: View where Thing.ID == String {
    let page: BookLayouts.Screen
    let things: [Thing]
    let layout: BookLayout
    let places: ScrollPlaces
    @ViewBuilder let chips: () -> Chips
    @ViewBuilder let row: (Thing) -> Row
    @ViewBuilder let cell: (Thing) -> Cell
    @Environment(AppModel.self) private var app
    @ScaledMetric(relativeTo: .footnote) private var scaled: CGFloat = 104
    @Environment(\.dynamicTypeSize) private var type
    /// Very large text gets one column on a phone: in two its words are cut.
    private var cover: CGFloat { type.isAccessibilitySize ? 240 : min(scaled, 160) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let library = app.library, let notice = LibraryNotice(app: app, library: library) { NoticeBox(notice: notice) }
                ScrollView(.horizontal) { HStack(spacing: 8, content: chips) }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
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
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: cover), spacing: 14, alignment: .top)], spacing: 16) {
                        ForEach(things) { cell($0) }
                    }
                    .scrollTargetLayout()
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .scrollPosition(id: places.binding(page, first: things.first?.id), anchor: .top)
    }
}

/// Every book, or those not started or in progress with one tap.
private struct BooksPage: View {
    let tools: LibraryTools
    let navigation: Navigation
    let isBesidePage: Bool
    let chosen: LibraryStop?
    @Environment(AppModel.self) private var app

    private var library: LibraryModel { tools.library }

    var body: some View {
        // When the library can't load, the books on the device stand in for it.
        let all = tools.browse.showsDownloadsOnly ? tools.browse.downloaded : library.books
        let shown = library.arranged(all)
        LibraryWall(page: .books, things: shown, layout: navigation.layouts[.books], places: navigation.places) {
            ForEach(filters, id: \.self) { filter in
                Chip(filter.title, isOn: library.filter == filter) { show(library.filter == filter ? .all : filter) }
            }
        } row: { book in
            LibraryRow(book: book, isChosen: chosen == .book(book.id), tools: tools)
        } cell: { book in
            CoverCell(book: book, isChosen: chosen == .book(book.id), tools: tools)
        }
        .id("\(library.sort) \(library.filter) \(library.current?.id ?? "")")
        .overlay {
            if shown.isEmpty, !all.isEmpty {
                ContentUnavailableView("No \(library.filter.title) Books", systemImage: "line.3.horizontal.decrease.circle")
            } else {
                LibraryEmpty(library: library)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Filter and Sort", systemImage: "line.3.horizontal.decrease") {
                    Picker("Show", selection: Binding(get: { library.filter }, set: show)) {
                        ForEach(ProgressFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Sort By", selection: Binding(get: { library.sort }, set: sort)) {
                        ForEach(BookSort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if isBesidePage { LayoutButton(layout: Bindable(navigation.layouts)[.books]) }
                }
            }
        }
    }

    /// The two asked for most, and the one from the menu when it is on: a filter must be seen.
    private var filters: [ProgressFilter] {
        let usual: [ProgressFilter] = [.inProgress, .notStarted]
        return library.filter == .all || usual.contains(library.filter) ? usual : [library.filter] + usual
    }

    private func show(_ filter: ProgressFilter) {
        navigation.places.forget(.books)
        library.filter = filter
    }

    private func sort(_ sort: BookSort) {
        navigation.places.forget(.books)
        library.sort = sort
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
            ForEach(ShelfOrder.allCases, id: \.self) { order in
                Chip(order.title, isOn: browse.order == order) {
                    for page in [BookLayouts.Screen.series, .authors, .narrators] { navigation.places.forget(page) }
                    browse.order = order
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

    var body: some View {
        Button(action: open) {
            VStack(alignment: isRound ? .center : .leading, spacing: 6) {
                Square(content: picture)
                    .overlay {
                        if isChosen { RoundedRectangle(cornerRadius: isRound ? 500 : 12).stroke(.tint, lineWidth: 3) }
                    }
                VStack(alignment: isRound ? .center : .leading, spacing: 1) {
                    Text(name).font(.footnote.weight(.medium)).lineLimit(type.isAccessibilitySize ? 5 : 2)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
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
            if let error = browse.listsError, lists != nil {
                Label(error.message, systemImage: "wifi.exclamationmark").font(.subheadline).foregroundStyle(.secondary)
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
