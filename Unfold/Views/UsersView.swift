import SwiftUI
import UnfoldKit

/// The server's accounts, for admins: who is listening now, add, switch off, change type or
/// download permission, reset a password, delete.
struct UsersView: View {
    @State var model: UsersModel
    @State private var adding = false

    var body: some View {
        List {
            if let error = model.error {
                Text(error).foregroundStyle(.red)
            }
            ForEach(model.users) { user in
                NavigationLink {
                    UserDetailView(model: model, userID: user.id)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.username).font(.headline)
                            Text(subtitle(user)).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.online.contains(user.id) {
                            Image(systemName: "headphones").foregroundStyle(.tint).accessibilityLabel("Listening now")
                        }
                    }
                }
            }
        }
        .navigationTitle("Users")
        .toolbar {
            Button("Add User", systemImage: "plus") { adding = true }
        }
        .sheet(isPresented: $adding) { AddUserView(model: model) }
        .overlay { if model.isLoading, model.users.isEmpty { ProgressView() } }
        .task { await model.load() }
        .refreshable { await model.load() }
    }

    private func subtitle(_ user: ServerUser) -> String {
        var parts = [user.type.title]
        if !user.isActive { parts.append("Off") }
        if user.isLocked { parts.append("Locked") }
        return parts.joined(separator: " · ")
    }
}

struct UserDetailView: View {
    let model: UsersModel
    let userID: String
    @State private var newPassword = ""
    @State private var passwordSaved = false
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let user = model.users.first(where: { $0.id == userID }) {
            Form {
                Section {
                    LabeledContent("Type", value: user.type.title)
                    if model.canChangeTypeOrActive(user) {
                        Picker("Change Type", selection: Binding(get: { user.type },
                                                                 set: { type in Task { await model.setType(type, for: user) } })) {
                            ForEach(AccountType.assignable, id: \.self) { Text($0.title).tag($0) }
                        }
                        Toggle("Can Sign In", isOn: Binding(get: { user.isActive },
                                                            set: { on in Task { await model.setActive(on, for: user) } }))
                    }
                    if model.canEdit(user) {
                        Toggle("Can Download", isOn: Binding(get: { user.permissions.download },
                                                             set: { on in Task { await model.setDownload(on, for: user) } }))
                    }
                    if let seen = user.lastSeen {
                        LabeledContent("Last Seen", value: Date(timeIntervalSince1970: seen / 1000).formatted(.relative(presentation: .named)))
                    }
                }
                if model.canEdit(user) {
                    Section("Reset Password") {
                        SecureField("New Password", text: $newPassword)
                            .textContentType(.newPassword)
                        Button(passwordSaved ? "Password Changed" : "Set Password") {
                            Task {
                                passwordSaved = await model.resetPassword(newPassword, for: user)
                                if passwordSaved { newPassword = "" }
                            }
                        }
                        .disabled(newPassword.isEmpty)
                    }
                }
                if model.canDelete(user) {
                    Section {
                        Button("Delete \(user.username)", role: .destructive) { confirmDelete = true }
                    }
                }
                if let error = model.error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle(user.username)
            .confirmationDialog("Delete \(user.username)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task {
                        await model.delete(user)
                        dismiss()
                    }
                }
            } message: {
                Text("Their listening history and bookmarks go too. This can't be undone.")
            }
        } else {
            ContentUnavailableView("Account Removed", systemImage: "person.crop.circle.badge.xmark")
        }
    }
}

struct AddUserView: View {
    let model: UsersModel
    @State private var username = ""
    @State private var password = ""
    @State private var type = AccountType.user
    @State private var canDownload = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(.newPassword)
                Picker("Type", selection: $type) {
                    ForEach(AccountType.assignable, id: \.self) { Text($0.title).tag($0) }
                }
                if type != .admin {
                    Toggle("Can Download", isOn: $canDownload)
                }
                if let error = model.error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("Add User")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Task {
                            if await model.add(username: username, password: password, type: type, canDownload: canDownload) {
                                dismiss()
                            }
                        }
                    }
                    .disabled(username.isEmpty || password.isEmpty)
                }
            }
        }
    }
}
