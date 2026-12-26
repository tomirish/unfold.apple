import SwiftUI
import UnfoldKit

extension HomeRow {
    /// A list's name is the server's.
    @MainActor func title(in home: HomeModel?) -> String {
        switch self {
        case .list(let id): home?.lists.first { $0.id == id }?.name ?? ""
        case .continueListening: "Continue Listening"
        case .upNext: "Up Next"
        case .continueSeries: "Continue Series"
        case .recentlyAdded: "Recently Added"
        case .discover: "Discover"
        case .listenAgain: "Listen Again"
        case .downloaded: "Downloaded"
        }
    }

    /// What is in it, in a few words.
    @MainActor func explanation(in home: HomeModel, library: Library?) -> String {
        switch self {
        case .list(let id): home.lists.first { $0.id == id }?.explanation(library: library) ?? ""
        case .continueListening: "Always shown"
        case .upNext: "What plays after this book"
        case .continueSeries: "The next book of your other series"
        case .recentlyAdded: "The newest books in your library"
        case .discover: "Books you haven't started, new ones each day"
        case .listenAgain: "Books you finished"
        case .downloaded: "Books on this device"
        }
    }

    var symbol: String {
        switch self {
        case .continueListening: "play.circle"
        case .upNext: PlayerPanel.upNext.symbol
        case .continueSeries: "books.vertical"
        case .recentlyAdded: "plus.square"
        case .discover: "binoculars"
        case .listenAgain: "arrow.counterclockwise"
        case .downloaded: "arrow.down.circle"
        case .list: "list.bullet"
        }
    }
}

extension BookList.Kind {
    var title: String { self == .playlist ? "Playlist" : "Collection" }
}

private extension HomeList {
    /// What it is, or why it is not on Home.
    func explanation(library: Library?) -> String {
        if isGone { return "Not on your server" }
        return library?.id == libraryID ? kind.title : "\(kind.title) in another library"
    }
}

/// The rows of Home: on or off, in any order. Every change is on Home at once.
struct CustomizeHome: View {
    @Bindable var home: HomeModel
    let library: LibraryModel
    let browse: BrowseModel
    let client: ABSClient
    /// Whether a row has nothing to show now, and is not on Home for that.
    let isEmpty: (HomeRow) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var asksToReset = false
    @State private var showsLists = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(home.layout.rows, id: \.self) { row in
                        HomeRowSwitch(home: home, row: row, library: library.current, isEmpty: !library.books.isEmpty && isEmpty(row), isOn: $home.layout[row])
                    }
                        .onMove { home.layout.move(from: $0, to: $1) }
                } footer: {
                    Text("A row with nothing in it stays away.")
                }
                Section {
                    // A link does nothing in a list with handles.
                    Button { showsLists = true } label: {
                        HStack {
                            Label { Text("Collections and Playlists") } icon: { Image(systemName: "list.bullet").foregroundStyle(.tint) }
                            Spacer(minLength: 8)
                            if !home.lists.isEmpty { Text("\(home.lists.count)").foregroundStyle(.secondary) }
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .contentShape(.rect)
                    }
                    .foregroundStyle(.primary)
                }
                Section {
                    Button("Reset Home") { asksToReset = true }
                        .disabled(home.layout == HomeLayout())
                        .confirmationDialog("Reset Home?", isPresented: $asksToReset, titleVisibility: .visible) {
                            Button("Reset", role: .destructive) { withAnimation { home.reset() } }
                        } message: {
                            Text("The rows go back to how they were at first, without your collections and playlists.")
                        }
                } footer: {
                    Text("Kept on this device only.")
                }
            }
            // For the handles to drag by.
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Home")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showsLists) { HomeListsPage(home: home, library: library, browse: browse, client: client) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .barStays()
        }
    }
}

private struct HomeRowSwitch: View {
    let home: HomeModel
    let row: HomeRow
    let library: Library?
    let isEmpty: Bool
    @Binding var isOn: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if row == .continueListening {
            label
        } else {
            Toggle(isOn: $isOn) { label }
        }
    }

    /// The largest text needs the symbol's room.
    @ViewBuilder private var label: some View {
        if type.isAccessibilitySize {
            name
        } else {
            Label { name } icon: { Image(systemName: row.symbol).foregroundStyle(.tint) }
        }
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.title(in: home))
            Text(row.explanation(in: home, library: library)).font(.footnote).foregroundStyle(.secondary)
            if isOn, isEmpty { Text("Nothing to show right now").font(.footnote).foregroundStyle(.tint) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The collections and playlists of the library, with a checkmark at those on Home.
private struct HomeListsPage: View {
    let home: HomeModel
    let library: LibraryModel
    let browse: BrowseModel
    let client: ABSClient

    /// Chosen, and not among the lists of this library.
    private var others: [HomeList] { home.lists.filter { list in browse.lists?.contains { $0.id == list.id } != true } }

    private var error: ABSError? { browse.listsError ?? (library.couldNotLoad ? library.error : nil) }

    var body: some View {
        List {
            if let error {
                Section { Label(error.message, systemImage: "wifi.exclamationmark").font(.subheadline) }
            }
            ForEach([BookList.Kind.playlist, .collection], id: \.self) { kind in
                let lists = browse.lists?.filter { $0.kind == kind } ?? []
                if !lists.isEmpty {
                    Section("\(kind.title)s") {
                        ForEach(lists) { list in
                            HomeListRow(name: list.name, detail: bookCount(list.books.count), covers: list.covers, isChosen: home.lists.contains { $0.id == list.id },
                                        client: client) { home.choose(list) }
                        }
                    }
                }
            }
            if !others.isEmpty {
                Section("On Home") {
                    ForEach(others) { list in
                        HomeListRow(name: list.name, detail: list.explanation(library: library.current), covers: home.list(list.id)?.covers ?? [], isChosen: true,
                                    client: client) { home.drop(list.id) }
                    }
                }
            }
        }
        .overlay {
            if browse.lists == nil, error == nil, others.isEmpty {
                ProgressView()
            } else if browse.lists?.isEmpty == true, others.isEmpty {
                ContentUnavailableView("No Lists", systemImage: "list.bullet.rectangle",
                                       description: Text("Playlists of yours and collections on your server show up here."))
            }
        }
        .navigationTitle("Collections and Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .barStays()
        .task { await browse.loadLists() }
    }
}

private struct HomeListRow: View {
    let name: String
    let detail: String
    let covers: [BookSummary]
    let isChosen: Bool
    let client: ABSClient
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            RowStack {
                ShelfPicture(covers: covers, client: client, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isChosen { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint).accessibilityHidden(true) }
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
