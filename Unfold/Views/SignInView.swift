import SwiftUI
import UnfoldKit

struct SignInView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: SignInModel

    private var failure: String? {
        if case .failed(let message) = model.state { return message }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("books.example.com", text: $model.address)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Server")
                } footer: {
                    if let warning = model.unencryptedWarning { Text(warning) }
                }
                Section("Username") {
                    TextField("Username", text: $model.username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    SecureField("Password", text: $model.password)
                        .textContentType(.password)
                } header: {
                    Text("Password")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let failure { Text(failure).foregroundStyle(.red) }
                        Text("Unfold is an independent app for Audiobookshelf. It is not made by the Audiobookshelf project.")
                    }
                }
            }
            .navigationTitle("Sign In")
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task {
                        if let credentials = await model.signIn() { await app.finishSignIn(credentials) }
                    }
                } label: {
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
        }
    }
}

#if DEBUG
#Preview("Sign In") {
    SignInView(model: SignInModel(transport: PreviewTransport()))
        .environment(AppModel(store: InMemorySecretStore(), transport: PreviewTransport()))
}
#endif
