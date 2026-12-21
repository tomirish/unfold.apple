import SwiftUI
import UnfoldKit

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let library = app.library, let player = app.player, let client = app.client {
                LibraryView(library: library, player: player, client: client)
            } else if app.isStarting {
                ProgressView()
            } else {
                SignInView(model: app.signIn)
            }
        }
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
