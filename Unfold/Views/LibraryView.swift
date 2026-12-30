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

    private var path: Binding<[LibraryStop]> {
        Binding(get: { isWide ? [] : navigation.libraryPath }, set: { if !isWide { navigation.libraryPath = $0 } })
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
                .navigationDestination(for: LibraryStop.self) { page($0) }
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

/// Why the books below are not the whole story, with what to do about it. Nil when they are, and
/// when there are none: then `LibraryEmpty` says it.
@MainActor
struct LibraryNotice {
    let message: String
    let symbol: String
    let action: String
    let run: () -> Void

    init?(app: AppModel, library: LibraryModel) {
        guard !library.books.isEmpty || library.standsIn(for: app.downloads.downloaded) else { return nil }
        if app.signInNeeded {
            message = ABSError.signedOut.message
            symbol = "person.crop.circle.badge.exclamationmark"
            action = "Sign In"
            run = { app.isAskingToSignIn = true }
        } else if let error = library.error {
            message = error.message
            symbol = "wifi.exclamationmark"
            action = "Try Again"
            run = { Task { await library.load() } }
        } else {
            return nil
        }
    }
}

/// The notice above the books.
struct NoticeBox: View {
    let notice: LibraryNotice

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(notice.message, systemImage: notice.symbol)
            Button(notice.action, action: notice.run)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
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

struct BookRow: View {
    let book: BookSummary
    let detail: String
    let client: ABSClient
    var downloaded = false

    var body: some View {
        RowStack {
            CoverView(bookID: book.id, client: client, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            if downloaded {
                Spacer()
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.secondary).accessibilityLabel("Downloaded")
            }
        }
        .accessibilityElement(children: .combine)
        .bookMenu(book.id)
    }
}
