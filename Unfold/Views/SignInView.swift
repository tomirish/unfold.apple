import SwiftUI
import UnfoldKit

/// The first screen: sign in to your Audiobookshelf account. The address is checked as you type,
/// so you know before signing in that it is an Audiobookshelf server Unfold can use.
struct SignInView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: SignInModel
    @State private var showPassword = false
    @FocusState private var focus: Field?

    private enum Field { case address, username, password }

    private var failure: String? {
        if case .failed(let message) = model.state { return message }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Image("Logo")
                            .resizable()
                            .frame(width: 88, height: 88)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                            .accessibilityHidden(true)
                        Text("Unfold").font(.largeTitle.bold())
                        Text("Sign in to your Audiobookshelf account").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    HStack(spacing: 2) {
                        Text("https://").foregroundStyle(.tint)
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
                } header: {
                    Text("Server Address")
                } footer: {
                    Text(addressNote)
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
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let failure { Text(failure).foregroundStyle(.red) }
                        Text("Unfold is an independent app for Audiobookshelf. It is not made by the Audiobookshelf project.")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: signIn) {
                    Group {
                        if model.state == .working { ProgressView() } else { Text("Sign In") }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color("OnAccent"))
                .controlSize(.large)
                .disabled(!model.canSignIn)
                .padding()
                .background(.bar)
            }
            .task(id: model.address) {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                await model.checkServer()
            }
            .onAppear { if model.address.isEmpty { focus = .address } }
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
        case .problem(let message): message
        default: "Add the port if it isn't 443, like books.example.com:13378."
        }
    }

    private func signIn() {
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
