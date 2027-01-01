import SwiftUI
import UnfoldKit

/// The first window: sign in to your Audiobookshelf account, the address checked as you type.
struct MacSignInView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: SignInModel
    /// Shown over the library because the server refused the saved sign-in.
    var isAgain = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Image("Logo").resizable().frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("AudioLibrary").font(.largeTitle.bold())
                Text(isAgain ? ABSError.signedOut.message : "Sign in to your Audiobookshelf account").foregroundStyle(.secondary)
            }
            Form {
                LabeledContent("Server Address") {
                    HStack(spacing: 2) {
                        Text("https://").foregroundStyle(.tint)
                        TextField("Server Address", text: $model.address, prompt: Text("books.example.com"))
                            .labelsHidden()
                            .textContentType(.URL)
                        check
                    }
                }
                Text(note).font(.callout).foregroundStyle(.secondary)
                TextField("Username", text: $model.username).textContentType(.username)
                SecureField("Password", text: $model.password).textContentType(.password)
                if case .failed(let message) = model.state {
                    Text(message).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .frame(width: 440)
            .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { if let credentials = await model.signIn() { await app.finishSignIn(credentials) } }
            } label: {
                Group {
                    if model.state == .working { ProgressView().controlSize(.small) } else { Text("Sign In").onAccent() }
                }
                .frame(width: 200)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canSignIn)
            if isAgain { Button("Not Now") { dismiss() }.keyboardShortcut(.cancelAction) }
            Text("AudioLibrary is an independent app for Audiobookshelf. It is not made by the Audiobookshelf project.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: model.address) {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await model.checkServer()
        }
        .onDisappear { model.forgetPassword() }
    }

    @ViewBuilder private var check: some View {
        switch model.serverCheck {
        case .none: EmptyView()
        case .checking: ProgressView().controlSize(.small)
        case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Server found")
        case .problem: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).accessibilityLabel("Problem with this address")
        }
    }

    private var note: String {
        switch model.serverCheck {
        case .ready(let version) where !version.isEmpty: "Audiobookshelf \(version) found."
        case .problem(let message): message
        default: "Add the port if it isn't 443, like books.example.com:13378."
        }
    }
}
