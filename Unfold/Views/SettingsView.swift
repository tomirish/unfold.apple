import SwiftUI
import UnfoldKit

/// One page: the account, how playing works, what is on this device, the server's users for admins,
/// and the versions.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var refused: [String] = []

    var body: some View {
        let _ = Redraws.count("SettingsView")
        NavigationStack {
            List {
                Section("Account") {
                    LabeledContent("Name", value: app.credentials?.username ?? "")
                    LabeledContent("Server", value: app.credentials?.server.host ?? "")
                    if app.signInNeeded {
                        Button("Sign In Again") { app.isAskingToSignIn = true }
                    }
                    Button("Sign Out", role: .destructive) { Task { await app.signOut() } }
                }
                if !refused.isEmpty {
                    Section {
                        ForEach(refused, id: \.self) { Text($0) }
                    } header: {
                        Text("Not Taken by Your Server")
                    } footer: {
                        Text("Your server won't take the listening for these books. They may have been deleted there, or this account can't open them now. It is safe on this device, and Unfold tries again once a day.")
                    }
                }
                PlaybackSection(settings: app.playback)
                if let upNext = app.upNext, let ahead = app.ahead {
                    Section {
                        UpNextSettingsRows(upNext: upNext, ahead: ahead)
                    } header: {
                        Text("Up Next")
                    } footer: {
                        Text(UpNextSettingsRows.explanation)
                    }
                }
                Section("Downloads") {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        LabeledContent("On This Device", value: downloads)
                    }
                }
                if app.credentials?.isAdmin == true, let client = app.client, let me = app.credentials?.userID {
                    Section("Your Server") {
                        NavigationLink("Users") { UsersView(model: UsersModel(api: client, myID: me)) }
                    }
                }
                Section {
                    LabeledContent("Unfold", value: Self.version)
                    if let version = app.serverVersion {
                        LabeledContent("Audiobookshelf", value: version)
                    }
                } header: {
                    Text("Help")
                } footer: {
                    Text("Unfold is an independent app for Audiobookshelf. It is not made by the Audiobookshelf project.")
                }
            }
            .onAppear { refused = app.downloadStore.refusedBooks }
            .navigationTitle("Settings")
        }
    }

    private var downloads: String {
        let books = app.downloads.downloaded
        guard !books.isEmpty else { return "None" }
        return books.reduce(0) { $0 + app.downloadStore.size(of: $1) }.formatted(.byteCount(style: .file))
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
}

private struct PlaybackSection: View {
    @Bindable var settings: PlaybackSettings

    var body: some View {
        Section {
            skips("Skip Back", $settings.skipBack)
            skips("Skip Forward", $settings.skipForward)
            Picker("Speed for New Books", selection: $settings.newBookSpeed) {
                ForEach(BookSpeeds.choices, id: \.self) { Text(SpeedMenu.label($0)).tag($0) }
            }
            Toggle("Rewind When You Come Back", isOn: $settings.rewinds)
            SleepSettingsRows()
            Toggle("Lock the Progress Bar", isOn: $settings.isBarLocked)
        } header: {
            Text("Playback")
        } footer: {
            Text("After a break, Play starts 5 to 30 seconds earlier: the longer you were away, the more. After sleep the longer of the two counts. With the progress bar locked, here, on the Lock Screen and in the car, the skip buttons still work.")
        }
    }

    private func skips(_ title: String, _ length: Binding<Int>) -> some View {
        Picker(title, selection: length) {
            ForEach(PlaybackSettings.skips, id: \.self) { Text("\($0) Seconds").tag($0) }
        }
    }
}

/// The books on this device and the room each takes. Swipe to remove one.
struct DownloadsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            ForEach(app.downloads.downloaded) { book in
                if let client = app.client {
                    BookRow(book: book.summary, detail: app.downloadStore.size(of: book).formatted(.byteCount(style: .file)), client: client)
                }
            }
            .onDelete { gone in
                for id in gone.map({ app.downloads.downloaded[$0].id }) { app.downloads.delete(id) }
            }
        }
        .overlay {
            if app.downloads.downloaded.isEmpty {
                ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                       description: Text("Download a book from its page to listen with no connection."))
            }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
    }
}
