import SwiftUI
import UnfoldKit

/// The first screen: sign in to your Audiobookshelf account. The address is checked as you type,
/// so you know before signing in that it is an Audiobookshelf server Unfold can use.
struct SignInView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: SignInModel
    /// Shown over the library because the server refused the saved sign-in.
    var isAgain = false
    @Environment(\.dismiss) private var dismiss
    @State private var showPassword = false
    @FocusState private var focus: Field?

    @State private var isShort = false

    private enum Field { case address, username, password }
    private static let button = "Sign In"

    /// The logo and the name don't fit above the keyboard together with the fields and the button.
    /// They make way, rather than being cut off by the top of the screen.
    private var needsRoom: Bool { isShort && (focus == .username || focus == .password) }

    /// The last try's failure.
    private var failure: String? {
        if case .failed(let message) = model.state { message } else { nil }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in
                Form {
                    if isAgain || !needsRoom {
                        Section {
                            VStack(spacing: 8) {
                                if !needsRoom {
                                    Image("Logo")
                                        .resizable()
                                        .frame(width: 88, height: 88)
                                        .clipShape(RoundedRectangle(cornerRadius: 20))
                                        .accessibilityHidden(true)
                                    Text(AppName.name).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.5)
                                }
                                Text(isAgain ? ABSError.signedOut.message : "Sign in to your Audiobookshelf account")
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                        }
                    }
                    Section {
                        // At the largest text the address has the whole width, or its example is tiny.
                        RowStack(spacing: 2) {
                            Text("https://").foregroundStyle(.tint)
                            HStack(spacing: 2) {
                                TextField("books.example.com", text: $model.address)
                                    .textContentType(.URL)
                                    .keyboardType(.URL)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .focused($focus, equals: .address)
                                    .submitLabel(.next)
                                    .onSubmit { focus = .username }
                                    .accessibilityLabel("Server address")
                                checkMark
                            }
                        }
                    } header: {
                        Text("Server Address")
                    } footer: {
                        if case .problem(let message) = model.serverCheck {
                            Text(message).foregroundStyle(.red)
                        } else {
                            Text(addressNote)
                        }
                    }
                    Section {
                        Label {
                            TextField("Username", text: $model.username)
                                .textContentType(.username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .username)
                                .submitLabel(.next)
                                .onSubmit { focus = .password }
                        } icon: {
                            Image(systemName: "person")
                        }
                        .id(Field.username)
                        Label {
                            HStack {
                                Group {
                                    if showPassword {
                                        TextField("Password", text: $model.password)
                                    } else {
                                        SecureField("Password", text: $model.password)
                                    }
                                }
                                .textContentType(.password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .password)
                                .submitLabel(.go)
                                .onSubmit(signIn)
                                Button(showPassword ? "Hide Password" : "Show Password",
                                       systemImage: showPassword ? "eye.slash" : "eye") { showPassword.toggle() }
                                    .labelStyle(.iconOnly)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "lock")
                        }
                    }
                    // In the form, not in a bar over it: with the keyboard up a bar covers the fields.
                    Section {
                        VStack(spacing: 12) {
                            if let failure {
                                Label(failure, systemImage: "exclamationmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.red)
                            }
                            Button(action: signIn) {
                                Group {
                                    if model.state == .working { ProgressView().tint(Color("OnAccent")) } else { Text("Sign In") }
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .foregroundStyle(Color("OnAccent"))
                            .controlSize(.large)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .id(Self.button)
                    } footer: {
                        Text(AppName.isIndependent)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .animation(.default, value: needsRoom)
                // The system puts the field right against the keyboard, or partly under it. Once the
                // keyboard is up, the button shows below the password. The page moves no further
                // than that: on a tall screen, not at all.
                .onChange(of: focus) { show(focus, on: page) }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    show(focus, on: page)
                }
                .onChange(of: failure) { if failure != nil { withAnimation { page.scrollTo(Self.button) } } }
            }
            // Without the keyboard, which takes its room from the safe area.
            .onGeometryChange(for: Bool.self) { $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom < 900 } action: { isShort = $0 }
            .task(id: model.address) {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                await model.checkServer()
            }
            .onAppear {
                if model.address.isEmpty { focus = .address } else if isAgain { focus = .password }
            }
            .onDisappear { model.forgetPassword() }
            .toolbar {
                if isAgain {
                    ToolbarItem(placement: .cancellationAction) { Button("Not Now") { dismiss() } }
                }
            }
            .sensoryFeedback(trigger: model.state) { _, now in
                if case .failed = now { return .error }
                return nil
            }
            .sensoryFeedback(.success, trigger: model.serverCheck) { _, now in
                if case .ready = now { return true }
                return false
            }
        }
    }

    @ViewBuilder private var checkMark: some View {
        switch model.serverCheck {
        case .none:
            EmptyView()
        case .checking:
            ProgressView().accessibilityLabel("Checking the server")
        case .ready:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Server found")
        case .problem:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).accessibilityLabel("Problem with this address")
        }
    }

    private var addressNote: String {
        switch model.serverCheck {
        case .ready(let version) where !version.isEmpty: "Audiobookshelf \(version) found."
        default: "Add the port if it isn't 443, like books.example.com:13378."
        }
    }

    private func show(_ field: Field?, on page: ScrollViewProxy) {
        withAnimation {
            switch field {
            case .username: page.scrollTo(Field.username)
            case .password: page.scrollTo(Self.button)
            default: break
            }
        }
    }

    private var firstEmpty: Field? {
        func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
        if isBlank(model.address) { return .address }
        if isBlank(model.username) { return .username }
        return model.password.isEmpty ? .password : nil
    }

    /// With something missing, the button goes to the field that is empty. Otherwise the keyboard
    /// makes room for the answer.
    private func signIn() {
        guard model.state != .working else { return }
        focus = firstEmpty
        guard model.canSignIn else { return }
        Task {
            if let credentials = await model.signIn() { await app.finishSignIn(credentials) }
        }
    }
}

#if DEBUG
#Preview("Sign In") {
    SignInView(model: SignInModel(transport: PreviewTransport()))
        .environment(AppModel(store: InMemorySecretStore(), transport: PreviewTransport()))
}
#endif
