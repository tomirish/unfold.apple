import SwiftUI
import UnfoldKit

/// The account and its server, what is on this device, how the player looks, the server's users for
/// admins, and what Unfold is.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("progressScope") private var scope = ProgressScope.book
    @State private var refused: [String] = []

    var body: some View {
        NavigationStack {
            List {
                Section("Account") {
                    LabeledContent("Signed In As", value: app.credentials?.username ?? "")
                    LabeledContent("Server", value: app.credentials?.server.host ?? "")
                    if let version = app.serverVersion {
                        LabeledContent("Audiobookshelf", value: version)
                    }
                    if app.signInNeeded {
                        Button("Sign In Again") { app.isAskingToSignIn = true }
                    }
                    if app.credentials?.isAdmin == true, let client = app.client, let me = app.credentials?.userID {
                        NavigationLink("Users") { UsersView(model: UsersModel(api: client, myID: me)) }
                    }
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
                Section("On This Device") {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        LabeledContent("Downloads", value: downloads)
                    }
                }
                Section("Playback") {
                    Picker("Slider Shows", selection: $scope) {
                        Text("Whole Book").tag(ProgressScope.book)
                        Text("Chapter").tag(ProgressScope.chapter)
                    }
                }
                Section {
                    LabeledContent("Unfold", value: Self.version)
                } header: {
                    Text("About")
                } footer: {
                    Text("Unfold is an independent app for Audiobookshelf. It is not made by the Audiobookshelf project.")
                }
                Section {
                    Button("Sign Out", role: .destructive) { Task { await app.signOut() } }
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
