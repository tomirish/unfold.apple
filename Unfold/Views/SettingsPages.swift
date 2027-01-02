import SwiftUI
import UnfoldKit

/// What a row in Settings opens.
struct SettingsPageView: View {
    let page: SettingsPage
    /// Nil on the Mac while nobody is signed in. Its settings are a window of their own.
    let client: ABSClient?
    /// Goes to the books that are downloaded.
    let openDownloads: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        content.navigationTitle(page.title).inlineTitle()
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .playback: PlaybackPage(settings: app.playback)
        case .sleep:
            SettingsCards {
                Section { SleepSettingsRows() }
                NightTimerRows()
            }
        case .downloads: DownloadSettingsPage(open: openDownloads)
        case .appearance: AppearancePage(settings: app.appearance, playback: app.playback)
        case .server:
            if let client {
                ServerPage(client: client)
            } else {
                ContentUnavailableView("Not Signed In", systemImage: page.symbol, description: Text("Sign in to your server first."))
            }
        case .about: AboutPage()
        }
    }
}

/// Rows on cards, as in the system's own settings.
struct SettingsCards<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        Form { content }.formStyle(.grouped)
        #else
        List { content }.listStyle(.insetGrouped).listSectionSpacing(16).inPageColumn()
        #endif
    }
}

private struct PlaybackPage: View {
    @Bindable var settings: PlaybackSettings

    var body: some View {
        SettingsCards {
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
                    #if os(macOS)
                    Text("The skip buttons still work.")
                    #else
                    Text("Also on the Lock Screen and in the car. The skip buttons still work.")
                    #endif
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

/// Which server it is, who is signed in, and whether it has everything.
private struct ServerPage: View {
    let client: ABSClient
    @Environment(AppModel.self) private var app
    /// For admins.
    @State private var users: UsersModel?
    @State private var asksToSignOut = false
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        SettingsCards {
            Section {
                LabeledContent("Address", value: app.credentials?.server.host ?? "")
                if let version = app.serverVersion { LabeledContent("Audiobookshelf", value: "Version \(version)") }
                LabeledContent("Signed In As", value: app.credentials?.username ?? "")
            }
            if app.signInNeeded {
                Section { Button("Sign In Again") { app.isAskingToSignIn = true } }
            }
            if let sync = app.sync, let library = app.library { SyncSections(sync: sync, library: library, client: client) }
            if let users {
                Section {
                    #if os(macOS)
                    LabeledContent("Users") { Button("Manage Users…") { openWindow(id: MacUsersWindow.id) } }
                    #else
                    NavigationLink { UsersView(model: users, client: client) } label: {
                        LabeledContent("Users") { if !users.users.isEmpty { Text("\(users.users.count)") } }
                    }
                    #endif
                } footer: {
                    Text("Only admins see Users.")
                }
                .task { await users.load() }
            }
            Section {
                Button("Sign Out", role: .destructive) { asksToSignOut = true }
                    .signOutQuestion(isPresented: $asksToSignOut)
            }
        }
        .onAppear {
            if users == nil, app.credentials?.isAdmin == true { users = UsersModel(api: client, myID: app.credentials?.userID ?? "") }
        }
    }
}

/// Which version this is, in the words a question about it needs, and whose app this is.
private struct AboutPage: View {
    var body: some View {
        SettingsCards {
            Section { LabeledContent(AppName.name, value: "Version \(AppName.version)") }
            Section { Text(AppName.isIndependent) }
        }
    }
}

/// The app's name is the one the Home Screen shows, and is written nowhere else on these pages.
enum AppName {
    static let name = info("CFBundleDisplayName")
    static let version = "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))"
    static let isIndependent = "\(name) is an independent app for Audiobookshelf. It is not made by the Audiobookshelf project."

    private static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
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
        SettingsCards {
            if let ahead = app.ahead { DownloadSettingsSection(ahead: ahead) }
            Section {
                #if os(macOS)
                // They are in the sidebar, in the other window.
                LabeledContent("Downloaded Books", value: downloads)
                #else
                SettingsRow(title: "Downloaded Books", symbol: "books.vertical", open: open) { Text(downloads) }
                    .accessibilityValue(downloads)
                #endif
            } footer: {
                if let room { Text("\(DownloadsView.text(room)) free on this \(deviceName).") }
            }
        }
        .task(id: books.map(\.id)) {
            // Reads the disk beside the screen.
            let store = app.downloadStore, books = books
            (used, room) = await Task.detached { (books.reduce(0) { $0 + store.size(of: $1) }, store.room) }.value
        }
    }
}
