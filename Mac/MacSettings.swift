import SwiftUI
import UnfoldKit

/// The Mac's own window for the settings, with the pages of the iPhone. They hold without an account too, all but the server's.
struct MacSettings: View {
    @Environment(AppModel.self) private var app
    @State private var page = SettingsPage.playback

    var body: some View {
        TabView(selection: $page) {
            ForEach([SettingsPage.playback, .sleep, .downloads, .appearance, .server], id: \.self) { page in
                Tab(page.title, systemImage: page.symbol, value: page) {
                    SettingsPageView(page: page, client: app.client) {}
                }
            }
        }
        .frame(width: 560, height: 470)
    }
}

/// The server's accounts, for admins, from the page Server.
struct MacUsersWindow: View {
    static let id = "users"
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let client = app.client, app.credentials?.isAdmin == true {
                UsersView(model: UsersModel(api: client, myID: app.credentials?.userID ?? ""), client: client)
            }
        }
        .frame(minWidth: 420, minHeight: 360)
        .onChange(of: app.isSigningOut) { dismiss() }
    }
}
