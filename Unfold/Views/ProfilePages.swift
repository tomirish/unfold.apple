import SwiftUI
import UnfoldKit

/// What a row on Profile opens.
struct ProfilePageView: View {
    let page: ProfilePage
    let player: Player
    let client: ABSClient
    @Environment(AppModel.self) private var app

    var body: some View {
        content.navigationTitle(page.title).navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .downloads: DownloadsView()
        case .bookmarks: if let browse = app.browse { BookmarksPage(browse: browse, player: player, client: client) }
        case .recent: if let stats = app.stats { RecentPage(stats: stats).listStyle(.plain) }
        case .playback: PlaybackPage(settings: app.playback)
        case .sleep:
            PlainRows {
                NightTimerRows()
                Section("Always") { SleepSettingsRows() }
            }
        case .upNext:
            if let upNext = app.upNext { PlainRows { UpNextSettingsRows(upNext: upNext) } }
        case .appearance: AppearancePage(settings: app.appearance)
        case .account: AccountPage()
        case .users: UsersView(model: UsersModel(api: client, myID: app.credentials?.userID ?? "")).listStyle(.plain)
        case .help: HelpPage()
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
            skips("Skip Back", $settings.skipBack)
            skips("Skip Forward", $settings.skipForward)
            Picker("Speed for New Books", selection: $settings.newBookSpeed) {
                ForEach(BookSpeeds.choices, id: \.self) { Text(SpeedMenu.label($0)).tag($0) }
            }
            Toggle(isOn: $settings.rewinds) {
                Text("Rewind When You Come Back")
                Text("5 to 30 seconds, more after a longer break")
            }
            Toggle(isOn: $settings.isBarLocked) {
                Text("Lock the Progress Bar")
                Text("In Unfold, on the Lock Screen and in the car. The skip buttons still work.")
            }
            Toggle(isOn: $settings.hasButtonWords) {
                Text("Words Under the Player's Buttons")
                Text("Off shows only the symbols")
            }
        }
    }

    private func skips(_ title: String, _ length: Binding<Int>) -> some View {
        Picker(title, selection: length) {
            ForEach(PlaybackSettings.skips, id: \.self) { Text("\($0) Seconds").tag($0) }
        }
    }
}

private struct AccountPage: View {
    @Environment(AppModel.self) private var app
    @State private var asksToSignOut = false

    var body: some View {
        PlainRows {
            LabeledContent("Name", value: app.credentials?.username ?? "")
            LabeledContent("Server", value: app.credentials?.server.host ?? "")
            Button("Sign Out", role: .destructive) { asksToSignOut = true }
                .confirmationDialog("Sign out?", isPresented: $asksToSignOut, titleVisibility: .visible) {
                    Button("Sign Out", role: .destructive) { Task { await app.signOut() } }
                } message: {
                    Text("Your downloads stay on this device until someone else signs in on it. "
                        + "Listening your server does not have yet stays too, and is sent when you sign in again.")
                }
        }
    }
}

private struct HelpPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        PlainRows {
            Section {
                LabeledContent("Unfold", value: Self.version)
                if let version = app.serverVersion {
                    LabeledContent("Audiobookshelf", value: version)
                }
            } footer: {
                Text("Unfold is an independent app for Audiobookshelf. It is not made by the Audiobookshelf project.")
            }
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
}

/// Every bookmark by book, the book marked last first. A tap plays from there.
private struct BookmarksPage: View {
    let browse: BrowseModel
    let player: Player
    let client: ABSClient

    var body: some View {
        let groups = browse.bookmarks ?? []
        PlainRows {
            if !groups.isEmpty, let error = browse.bookmarksError {
                Label(error.message, systemImage: "wifi.exclamationmark").font(.subheadline)
            }
            ForEach(groups) { group in
                Section {
                    RowStack {
                        CoverView(bookID: group.book.id, client: client, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.book.title).font(.headline)
                            Text(group.book.author).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    ForEach(group.bookmarks) { mark in
                        Button { Task { await player.play(mark) } } label: {
                            TimedRow(seconds: mark.time) { Text(mark.title) }
                        }
                        .tint(.primary)
                        .accessibilityHint("Plays from here")
                    }
                }
            }
        }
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

private struct RecentPage: View {
    let stats: StatsModel

    var body: some View {
        Group {
            if let sessions = stats.summary?.recentSessions, !sessions.isEmpty {
                RecentSessions(sessions: sessions, title: ProfilePage.recent.title)
            } else if stats.summary != nil {
                ContentUnavailableView("No Listening Yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Listen to a book and it shows up here."))
            } else if let error = stats.error {
                CantLoad(title: "Can't Load Recent Listening", error: error) { await stats.load() }
            } else {
                ProgressView()
            }
        }
        .task { await stats.open() }
    }
}
