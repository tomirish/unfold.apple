import SwiftUI
import UnfoldKit

struct AccountView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var refused: [String] = []

    var body: some View {
        NavigationStack {
            List {
                Section("Server") {
                    LabeledContent("Address", value: app.credentials?.server.host ?? "")
                    if let version = app.serverVersion {
                        LabeledContent("Audiobookshelf", value: version)
                    }
                }
                if let client = app.client, let library = app.library {
                    Section {
                        NavigationLink("Listening Stats") { StatsView(client: client, library: library) }
                        if app.credentials?.isAdmin == true, let me = app.credentials?.userID {
                            NavigationLink("Users") { UsersView(model: UsersModel(api: client, myID: me)) }
                        }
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
                Section("This iPhone") {
                    Button("Sign Out", role: .destructive) {
                        Task {
                            dismiss()
                            await app.signOut()
                        }
                    }
                }
            }
            .task { refused = app.downloadStore.refusedBooks }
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
