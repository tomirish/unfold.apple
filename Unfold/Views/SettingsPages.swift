import SwiftUI
import UnfoldKit

/// What a row in Settings opens.
struct SettingsPageView: View {
    let page: SettingsPage
    let client: ABSClient
    /// Goes to the books that are downloaded.
    let openDownloads: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        content.navigationTitle(page.title).navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .playback: PlaybackPage(settings: app.playback)
        case .sleep:
            PlainRows {
                Section { SleepSettingsRows() }
                NightTimerRows()
            }
        case .downloads: DownloadSettingsPage(open: openDownloads)
        case .appearance: AppearancePage(settings: app.appearance, playback: app.playback)
        case .account: AccountPage(client: client)
        }
    }
}

/// Rows from edge to edge on the plain background, in groups with a line above and below.
struct PlainRows<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        List {
            Group { content }.listRowBackground(Color(.systemBackground))
        }
        .listStyle(.grouped)
        .listSectionSpacing(18)
        .scrollContentBackground(.hidden)
        .background(Color(.systemBackground))
        .environment(\.defaultMinListRowHeight, 56)
    }
}

private struct PlaybackPage: View {
    @Bindable var settings: PlaybackSettings

    var body: some View {
        PlainRows {
            Section {
                skips("Skip Back", $settings.skipBack)
                skips("Skip Forward", $settings.skipForward)
            }
            Section {
                Picker("Speed for New Books", selection: $settings.newBookSpeed) {
                    ForEach(BookSpeeds.choices, id: \.self) { Text(SpeedMenu.label($0)).tag($0) }
                }
                Toggle(isOn: $settings.rewinds) {
                    Text("Rewind When You Come Back")
                    Text("5 to 30 seconds, more after a longer break")
                }
            }
            Section {
                Toggle(isOn: $settings.isBarLocked) {
                    Text("Lock the Progress Bar")
                    Text("Also on the Lock Screen and in the car. The skip buttons still work.")
                }
            }
        }
    }

    private func skips(_ title: String, _ length: Binding<Int>) -> some View {
        Picker(title, selection: length) {
            ForEach(PlaybackSettings.skips, id: \.self) { Text("\($0) Seconds").tag($0) }
        }
    }
}

/// Whose account this is, on which server, and whether the server has everything.
private struct AccountPage: View {
    let client: ABSClient
    @Environment(AppModel.self) private var app
    /// For admins.
    @State private var users: UsersModel?
    @State private var asksToSignOut = false

    var body: some View {
        PlainRows {
            if let photo = app.photo {
                Section {
                    PhotoButton(photo: photo, name: app.credentials?.username ?? "")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .listSectionSeparator(.hidden)
            }
            Section {
                LabeledContent("Name", value: app.credentials?.username ?? "")
                LabeledContent("Server", value: app.credentials?.server.host ?? "")
            }
            if app.signInNeeded {
                Section { Button("Sign In Again") { app.isAskingToSignIn = true } }
            }
            if let sync = app.sync, let library = app.library { SyncSections(sync: sync, library: library, client: client) }
            if let users {
                Section {
                    NavigationLink { UsersView(model: users) } label: {
                        LabeledContent("Users") { if !users.users.isEmpty { Text("\(users.users.count)") } }
                    }
                } footer: {
                    Text("Only admins see Users.")
                }
                .task { await users.load() }
            }
            Section {
                Button("Sign Out", role: .destructive) { asksToSignOut = true }
                    .confirmationDialog("Sign out?", isPresented: $asksToSignOut, titleVisibility: .visible) {
                        Button("Sign Out", role: .destructive) { Task { await app.signOut() } }
                    } message: {
                        Text("Your downloads stay on this device until someone else signs in on it. "
                            + "Listening your server does not have yet stays too, and is sent when you sign in again.")
                    }
            }
        }
        .onAppear {
            if users == nil, app.credentials?.isAdmin == true { users = UsersModel(api: client, myID: app.credentials?.userID ?? "") }
        }
    }
}

/// What is downloaded by itself, and the room it all takes. The books are in the Library.
private struct DownloadSettingsPage: View {
    let open: () -> Void
    @Environment(AppModel.self) private var app
    @State private var used: Int?
    @State private var room: Int64?

    private var books: [DownloadedBook] { app.downloads.downloaded }

    /// "3 · 574.9 MB"
    private var downloads: String {
        guard !books.isEmpty else { return "None" }
        return "\(books.count)" + (used.map { " · \(DownloadsView.text(Int64($0)))" } ?? "")
    }

    var body: some View {
        PlainRows {
            if let ahead = app.ahead { DownloadSettingsSection(ahead: ahead) }
            Section {
                SettingsRow(title: "Downloads", symbol: "books.vertical", open: open) { Text(downloads) }
            } footer: {
                if let room { Text("\(DownloadsView.text(room)) free on this \(UIDevice.current.localizedModel).") }
            }
        }
        .task(id: books.map(\.id)) {
            // Reads the disk beside the screen.
            let store = app.downloadStore, books = books
            (used, room) = await Task.detached { (books.reduce(0) { $0 + store.size(of: $1) }, store.room) }.value
        }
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
                            TimedRow(seconds: mark.time) { Text(mark.title) }.padding(.vertical, 11).frame(minHeight: 44)
                        }
                        .inLibraryList()
                        .tint(.primary)
                        .accessibilityHint("Plays from here")
                    }
                }
            }
        }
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

/// What was heard lately, from Stats.
struct RecentPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let stats = app.stats
        Group {
            if let sessions = stats?.summary?.recentSessions, !sessions.isEmpty {
                RecentSessions(sessions: sessions, title: "Recent Listening").listStyle(.plain)
            } else if stats?.summary != nil {
                ContentUnavailableView("No Listening Yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Listen to a book and it shows up here."))
            } else if let error = stats?.error {
                CantLoad(title: "Can't Load Recent Listening", error: error) { await stats?.load() }
            } else {
                ProgressView()
            }
        }
        .task { await stats?.open() }
    }
}
