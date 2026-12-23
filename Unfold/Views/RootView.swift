import SwiftUI
import UnfoldKit

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            if let library = app.library, let player = app.player, let client = app.client {
                MainView(library: library, player: player, client: client).id(ObjectIdentifier(library))
            } else if app.isStarting {
                ProgressView()
            } else {
                SignInView(model: app.signIn)
            }
        }
        .sheet(isPresented: $app.isAskingToSignIn) { SignInView(model: app.signIn, isAgain: true) }
        .task { await app.start() }
    }
}

#if DEBUG
#Preview("Library, signed in") {
    RootView().environment(PreviewData.app())
}

#Preview("Signed out") {
    RootView().environment(AppModel(store: InMemorySecretStore(), transport: PreviewTransport()))
}
#endif
