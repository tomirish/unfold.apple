import SwiftUI
import UnfoldKit

/// The Library: its page, and what is opened from it. In a narrow window the page pushes the book; in a wide
/// one, lying or upright, the two are side by side, and the list can be put away. The other half has the player
/// until something is opened. The system's split view hides the pages upright.
struct LibraryView: View {
    @Bindable var library: LibraryModel
    let browse: BrowseModel
    let player: Player
    let client: ABSClient
    @Bindable var navigation: Navigation
    /// Room for the book beside the page.
    let isWide: Bool
    let openPlayer: () -> Void

    private var isListAway: Bool { isWide && navigation.isListHidden }

    /// What lies on the main page: a list or the search, and in a narrow window what was opened.
    private enum Place: Hashable { case top, stop(LibraryStop) }

    private var path: Binding<[Place]> {
        Binding(get: { (navigation.libraryTop == nil ? [] : [.top]) + (isWide ? [] : navigation.libraryPath.map(Place.stop)) }, set: { places in
            if !isWide {
                navigation.libraryPath = places.compactMap { if case .stop(let stop) = $0 { stop } else { nil } }
            }
            if !places.contains(.top), navigation.libraryTop != nil {
                if navigation.isSearching { browse.query = "" }
                navigation.go(to: .books)
            }
        })
    }

    /// Beside the page: what stands on the first thing opened.
    private var rest: Binding<[LibraryStop]> {
        Binding(get: { Array(navigation.libraryPath.dropFirst()) },
                set: { navigation.libraryPath = Array(navigation.libraryPath.prefix(1)) + $0 })
    }

    var body: some View {
        let _ = Redraws.count("LibraryView")
        ListBesidePage(isWide: isWide, isListAway: isListAway, isHalf: true) { list } page: { chosen }
    }

    private var list: some View {
        NavigationStack(path: path) {
            LibraryPages(tools: tools { navigation.libraryPath = [$0] }, navigation: navigation,
                         isBesidePage: isWide, chosen: isWide ? navigation.libraryPath.first : nil)
                // The system keeps the room of the menu at the side free in every list, this one in the middle too.
                .ignoresSafeArea(isWide ? .container : [], edges: .trailing)
                .navigationDestination(for: Place.self) { place in
                    switch place {
                    case .top:
                        LibraryTopPage(tools: tools { navigation.libraryPath = [$0] }, navigation: navigation, isWide: isWide,
                                       chosen: isWide ? navigation.libraryPath.first : nil)
                            .ignoresSafeArea(isWide ? .container : [], edges: .trailing)
                    case .stop(let stop): page(stop)
                    }
                }
        }
    }

    /// What was opened from the list, beside it, or the player. The button for the list is in the bar of each.
    @ViewBuilder private var chosen: some View {
        if let first = navigation.libraryPath.first {
            NavigationStack(path: rest) {
                page(first)
                    .toolbar {
                        // First, so it is in the same place as on the player.
                        listButton
                        ToolbarSpacer(.fixed, placement: .topBarLeading)
                        // Back to the player. The system has no button for it: this is the first page here.
                        NearListItem {
                            Button("Back", systemImage: "chevron.backward") { navigation.libraryPath = [] }
                        }
                    }
                    .navigationDestination(for: LibraryStop.self) { page($0).toolbar { listButton } }
            }
            .id(first)
        } else {
            PlayerHalf(tools: tools { navigation.libraryPath = [$0] }, navigation: navigation)
        }
    }

    private var listButton: SideListButton { SideListButton(isListAway: $navigation.isListHidden, isOnPage: true) }

    private func page(_ stop: LibraryStop) -> some View {
        LibraryStopPage(stop: stop, tools: tools { navigation.libraryPath.append($0) }, path: $navigation.libraryPath, openPlayer: openPlayer)
    }

    private func tools(_ open: @escaping (LibraryStop) -> Void) -> LibraryTools {
        LibraryTools(library: library, browse: browse, player: player, client: client, open: open)
    }
}

/// Above the books when the server wants a new sign-in. That it can't be reached is on the sync sign alone, and with no
/// book to show `LibraryEmpty` says either.
struct SignInNotice: View {
    let library: LibraryModel
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.signInNeeded, !library.books.isEmpty || library.standsIn(for: app.downloads.downloaded) {
            VStack(alignment: .leading, spacing: 10) {
                Label(ABSError.signedOut.message, systemImage: "person.crop.circle.badge.exclamationmark")
                Button("Sign In") { app.isAskingToSignIn = true }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
        }
    }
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
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color("OnAccent"))
            }
        } else {
            ContentUnavailableView("No Books Yet", systemImage: "books.vertical",
                                   description: Text("Books added to this library on your server show up here."))
        }
    }
}
