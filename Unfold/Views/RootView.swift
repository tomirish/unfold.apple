import SwiftUI
import UnfoldKit

struct RootView: View {
    @Environment(AppModel.self) private var app
    /// The book on a widget that was tapped, until the tabs are there to show it.
    @State private var tappedBook: String?

    var body: some View {
        @Bindable var app = app
        Group {
            if let library = app.library, let player = app.player, let client = app.client {
                MainView(library: library, player: player, client: client, tappedBook: $tappedBook).id(ObjectIdentifier(library))
            } else if app.isStarting {
                ProgressView()
            } else {
                SignInView(model: app.signIn)
            }
        }
        .sheet(isPresented: $app.isAskingToSignIn) { SignInView(model: app.signIn, isAgain: true) }
        .task { await app.start() }
        .onOpenURL { url in
            Task {
                await app.start()
                if let address = SignInLink.address(in: url) {
                    app.prefillSignIn(address)
                } else if app.player != nil {
                    tappedBook = WidgetLink.bookID(in: url)
                }
            }
        }
        .accent(app.appearance.picked)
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
