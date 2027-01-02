import SwiftUI
import UnfoldKit

/// The server's accounts, for admins: who listened last and to what, and the way to add one. A tap opens the page of one.
struct UsersView: View {
    @State var model: UsersModel
    let client: ABSClient
    @State private var adding = false

    var body: some View {
        List {
            if let error = model.error {
                Text(error).foregroundStyle(.red)
            }
            ForEach(model.users) { user in
                NavigationLink {
                    UserPage(model: model, userID: user.id, client: client)
                } label: {
                    UserRow(user: user, isListening: model.listening.contains(user.id))
                }
            }
        }
        .fillsLate(isEmpty: model.users.isEmpty)
        .inPageColumn()
        .navigationTitle("Users")
        .largeTitle()
        .toolbar {
            Button("Add User", systemImage: "plus") { adding = true }
        }
        .sheet(isPresented: $adding) { AddUserView(model: model) }
        .overlay { if model.isLoading, model.users.isEmpty { ProgressView() } }
        .task { await model.load() }
        .refreshable { await model.load() }
    }
}

private struct UserRow: View {
    let user: ServerUser
    let isListening: Bool
    @Environment(\.dynamicTypeSize) private var type

    private var label: String? { user.type == .user ? nil : user.type.title }
    private var line: String { user.line(isListening: isListening) }
    private var headphones: some View { Image(systemName: "headphones").foregroundStyle(.tint) }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                RowStack(spacing: 8) {
                    Text(user.username).font(.headline)
                    if let label {
                        Text(label).font(.caption).foregroundStyle(.secondary).fixedSize()
                            .padding(.horizontal, 7).padding(.vertical, 2).background(.quaternary, in: .rect(cornerRadius: 6))
                    }
                    // At the end of the row it would take the width from the largest words.
                    if isListening, type.isAccessibilitySize { headphones }
                }
                Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? nil : 1)
            }
            Spacer(minLength: 8)
            if isListening, !type.isAccessibilitySize { headphones }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([user.username, label, spoken(line)].compactMap(\.self).joined(separator: ", "))
    }
}

/// A line in parts as one sentence.
private func spoken(_ line: String) -> String { line.replacing(" · ", with: ", ") }

/// What somebody listens to, and the way to change their account.
struct UserPage: View {
    let model: UsersModel
    let userID: String
    let client: ABSClient
    @State private var listening: UserListening
    @State private var isEditing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    init(model: UsersModel, userID: String, client: ABSClient) {
        self.model = model
        self.userID = userID
        self.client = client
        _listening = State(initialValue: model.listening(of: userID))
    }

    private var user: ServerUser? { model.users.first { $0.id == userID } }

    var body: some View {
        Group {
            if let user {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        let heading = user.heading(isListening: model.listening.contains(userID))
                        Text(heading).foregroundStyle(.secondary).accessibilityLabel(spoken(heading))
                        details(of: user)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
                .background(Color.page)
                .navigationTitle(user.username)
                .toolbar {
                    if model.canEdit(user) { Button("Edit User", systemImage: "pencil") { isEditing = true } }
                }
                .task { await listening.load() }
                .refreshable { await listening.load() }
            } else {
                ContentUnavailableView("Account Removed", systemImage: "person.crop.circle.badge.xmark")
            }
        }
        .largeTitle()
        // Deleted there, the page goes with the sheet.
        .sheet(isPresented: $isEditing, onDismiss: { if user == nil { dismiss() } }) { EditUserView(model: model, userID: userID) }
    }

    @ViewBuilder private func details(of user: ServerUser) -> some View {
        if let books = listening.books {
            if let error = listening.error { StatsNotice(error: error) { await listening.load() } }
            if !books.isEmpty || listening.seconds ?? 0 > 0 { tiles }
            if books.isEmpty {
                ContentUnavailableView("No Books Yet", systemImage: "headphones", description: Text("A book \(user.username) listens to shows up here."))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Books").font(.headline).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                    latest(of: books)
                }
            }
        } else if let error = listening.error {
            CantLoad(title: "Can't Load the Books", error: error) { await listening.load() }
        } else {
            ProgressView("Loading the books").frame(maxWidth: .infinity).padding(.vertical, 40)
        }
    }

    /// Each on a card of its own, or as rows of one where the words need the width.
    @ViewBuilder private var tiles: some View {
        // In whole hours once there is one.
        let time = listening.seconds.map { Tile(length: $0 < 3600 ? $0 : ($0 / 3600).rounded(.down) * 3600, name: "Listened") }
        let all = [Tile(value: "\(listening.finished)", name: "Finished"), Tile(value: "\(listening.inProgress)", name: "In Progress"),
                   time ?? Tile(value: "–", spoken: "not known", name: "Listened")]
        if type > .xLarge {
            Figures(rows: all, isInARow: false)
        } else {
            HStack(spacing: 10) { ForEach(all, id: \.name) { tile($0) } }
        }
    }

    private func tile(_ tile: Tile) -> some View {
        VStack(spacing: 2) {
            Text(tile.value).font(.title2.bold())
            Text(tile.name).font(.subheadline).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .background(Color.card, in: .rect(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tile.name), \(tile.spoken)")
    }

    private func latest(of books: [UserBook]) -> some View {
        Card {
            VStack(spacing: 12) {
                ForEach(books.prefix(3)) { book in
                    if book.id != books[0].id { Divider() }
                    UserBookRow(book: book, client: client)
                }
                if books.count > 3 {
                    Divider()
                    NavigationLink { AllUserBooks(listening: listening, client: client) } label: {
                        HStack {
                            Text("All \(books.count) Books").foregroundStyle(.tint)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .frame(minHeight: 28)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Every book somebody began or finished, the latest first.
struct AllUserBooks: View {
    let listening: UserListening
    let client: ABSClient

    var body: some View {
        List(listening.books ?? []) { UserBookRow(book: $0, client: client) }
            .inPageColumn()
            .navigationTitle("All Books")
            .inlineTitle()
    }
}

/// A book of somebody else, and where they are in it.
private struct UserBookRow: View {
    let book: UserBook
    let client: ABSClient
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .headline) private var scaled = LibraryRow.cover

    private var title: String { book.title ?? "A book that is not in this library" }
    /// The library knows it where the server leaves it out.
    private var author: String? { book.author ?? app.library?.books.first { $0.id == book.id }?.author }

    var body: some View {
        let line = book.line()
        RowStack {
            CoverView(bookID: book.id, client: client, size: min(scaled, 90))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).lineLimit(type.isAccessibilitySize ? nil : 2)
                if let author, !author.isEmpty { Text(author).font(.subheadline).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? nil : 1) }
                if !book.isFinished, let part = book.part { HeardBar(part: part).padding(.vertical, 2) }
                Text(line).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, author ?? "", spoken(line)].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// The account of somebody: type, sign in, downloads, password, and deleting it.
struct EditUserView: View {
    let model: UsersModel
    let userID: String
    @State private var newPassword = ""
    @State private var passwordSaved = false
    @State private var confirmDelete = false
    @State private var confirmAdmin = false
    @State private var confirmOff = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let user = model.users.first(where: { $0.id == userID }) { form(user) }
            }
            .navigationTitle("Edit User")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
            .barStays()
        }
        #if os(macOS)
        // A sheet has no height of its own for rows that scroll.
        .frame(width: 440, height: 460)
        #endif
    }

    private func form(_ user: ServerUser) -> some View {
        SettingsCards {
            Section {
                if model.canChangeTypeOrActive(user) {
                    Picker("Type", selection: Binding(get: { user.type },
                                                             set: { type in
                        if type == .admin { confirmAdmin = true } else { Task { await model.setType(type, for: user) } }
                    })) {
                        ForEach(AccountType.assignable, id: \.self) { Text($0.title).tag($0) }
                    }
                    Toggle("Can Sign In", isOn: Binding(get: { user.isActive },
                                                        set: { on in
                        if on { Task { await model.setActive(true, for: user) } } else { confirmOff = true }
                    }))
                } else {
                    LabeledContent("Type", value: user.type.title)
                }
                if model.canEdit(user) {
                    Toggle("Can Download", isOn: Binding(get: { user.permissions.download },
                                                         set: { on in Task { await model.setDownload(on, for: user) } }))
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
        .confirmationDialog("Make \(user.username) an admin?", isPresented: $confirmAdmin, titleVisibility: .visible) {
            Button("Make Admin") { Task { await model.setType(.admin, for: user) } }
        } message: {
            Text("An admin can change your library and everyone's account, and delete both.")
        }
        .confirmationDialog("Stop \(user.username) from signing in?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Switch Off Sign In", role: .destructive) { Task { await model.setActive(false, for: user) } }
        } message: {
            Text("They can't use the server until you switch it on again.")
        }
        .confirmationDialog("Delete \(user.username)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    await model.delete(user)
                    // Else it says what went wrong.
                    if model.error == nil { dismiss() }
                }
            }
        } message: {
            Text("Their listening history and bookmarks go too. This can't be undone.")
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
                    .plainEntry()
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
            .inlineTitle()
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
