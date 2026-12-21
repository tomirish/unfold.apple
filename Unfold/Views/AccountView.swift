import SwiftUI
import UnfoldKit

struct AccountView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Server") {
                    LabeledContent("Address", value: app.credentials?.server.host ?? "")
                    if let version = app.serverVersion {
                        LabeledContent("Audiobookshelf", value: version)
                    }
                }
                if let client = app.client {
                    Section {
                        NavigationLink("Listening Stats") { StatsView(api: client) }
                        if app.credentials?.isAdmin == true, let me = app.credentials?.userID {
                            NavigationLink("Users") { UsersView(model: UsersModel(api: client, myID: me)) }
                        }
                    }
                }
                Section("This iPhone") {
                    Button("Sign Out", role: .destructive) {
                        Task {
                            dismiss()
                            await app.signOut()
                        }
                    }
                }
            }
            .navigationTitle(app.credentials?.username ?? "Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
