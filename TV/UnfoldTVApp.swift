import SwiftUI
import UnfoldKit

/// Unfold on Apple TV: sign in, shelves of covers, and a Now Playing screen for the remote.
/// Listening streams; Apple TV keeps no downloads.
@main
struct UnfoldTVApp: App {
    @State private var app = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TVRootView()
                .environment(app)
        }
        .onChange(of: phase) { _, now in
            if now == .active { Task { await app.cameToFront() } }
        }
    }
}

struct TVRootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            if let library = app.library, let player = app.player, let client = app.client {
                TVHomeView(library: library, player: player, client: client)
            } else if app.isStarting {
                ProgressView()
            } else {
                TVSignInView(model: app.signIn)
            }
        }
        .fullScreenCover(isPresented: $app.isAskingToSignIn) { TVSignInView(model: app.signIn, isAgain: true) }
        .task { await app.start() }
    }
}

/// Sign in with the remote: the address is checked once it is typed.
struct TVSignInView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: SignInModel
    /// Shown over the library because the server refused the saved sign-in. Menu closes it.
    var isAgain = false

    var body: some View {
        HStack(spacing: 80) {
            VStack(spacing: 20) {
                Image("Logo").resizable().frame(width: 220, height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 48))
                    .accessibilityHidden(true)
                Text("AudioLibrary").font(.title.bold())
                Text(isAgain ? ABSError.signedOut.message : "Sign in to your Audiobookshelf account").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 24) {
                TextField("Server address, like books.example.com", text: $model.address)
                    .plainEntry()
                    .textContentType(.URL)
                    .onSubmit { Task { await model.checkServer() } }
                Text(note).font(.callout).foregroundStyle(.secondary)
                TextField("Username", text: $model.username).plainEntry().textContentType(.username)
                SecureField("Password", text: $model.password).textContentType(.password)
                if case .failed(let message) = model.state { Text(message).foregroundStyle(.red) }
                Button {
                    Task { if let credentials = await model.signIn() { await app.finishSignIn(credentials) } }
                } label: {
                    if model.state == .working { ProgressView() } else { Text("Sign In") }
                }
                .disabled(!model.canSignIn)
                Text("AudioLibrary is an independent app for Audiobookshelf. It is not made by the Audiobookshelf project.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(width: 900)
        }
        .padding(80)
        .onDisappear { model.forgetPassword() }
    }

    private var note: String {
        switch model.serverCheck {
        case .ready(let version) where !version.isEmpty: "Audiobookshelf \(version) found."
        case .problem(let message): message
        case .checking: "Checking…"
        default: "https only. Add the port if it isn't 443."
        }
    }
}

/// Continue Listening and the library as shelves of covers. Choosing a book plays it.
struct TVHomeView: View {
    @Environment(AppModel.self) private var app
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    @State private var showPlayer = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 50) {
                    if player.session != nil {
                        Button { showPlayer = true } label: {
                            Label("Now Playing: \(player.session?.displayTitle ?? "")", systemImage: "waveform")
                        }
                    }
                    if !library.continueListening.isEmpty {
                        shelf("Continue Listening", library.continueListening)
                    }
                    shelf(library.current?.name ?? "Library", library.shown)
                }
                .padding(.vertical, 40)
            }
            .overlay {
                if library.books.isEmpty {
                    if library.isLoading {
                        ProgressView()
                    } else if let error = library.error {
                        ContentUnavailableView("Can't Load Books", systemImage: "wifi.exclamationmark", description: Text(error.message))
                    } else {
                        ContentUnavailableView("No Books Yet", systemImage: "books.vertical")
                    }
                }
            }
            .toolbar {
                if app.signInNeeded { Button("Sign In") { app.isAskingToSignIn = true } }
                Button("Sign Out") { Task { await app.signOut() } }
            }
        }
        .task { await library.load() }
        .fullScreenCover(isPresented: $showPlayer) {
            TVNowPlayingView(player: player, client: client)
        }
    }

    private func shelf(_ title: String, _ books: [BookSummary]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title).font(.title3.bold()).padding(.horizontal, 80)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 48) {
                    ForEach(books) { book in
                        Button {
                            Task {
                                await player.play(book.id)
                                if player.session?.libraryItemId == book.id { showPlayer = true }
                            }
                        } label: {
                            CoverView(bookID: book.id, client: client, size: 300)
                        }
                        .buttonStyle(.card)
                        .accessibilityLabel("\(book.title), \(book.author)")
                        .overlay(alignment: .bottom) {
                            Text(book.title).font(.caption).lineLimit(1).offset(y: 40)
                        }
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 40)
            }
            .scrollClipDisabled()
        }
    }
}

/// Now Playing for the remote: play and pause from the remote's button, the transport below.
struct TVNowPlayingView: View {
    let player: Player
    let client: ABSClient
    @Environment(\.dismiss) private var dismiss
    @State private var tint = CoverStore.unknownTint

    var body: some View {
        HStack(spacing: 80) {
            if let id = player.session?.libraryItemId {
                CoverView(bookID: id, client: client, size: 600)
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 20)
            }
            VStack(alignment: .leading, spacing: 28) {
                Text(player.session?.displayTitle ?? "").font(.title2.bold())
                Text(player.session?.displayAuthor ?? "").foregroundStyle(.secondary)
                // In the phone's order: the chapter, and under it how far the book is.
                VStack(alignment: .leading, spacing: 6) {
                    if let chapter = player.chapter { Text(chapter.title).font(.headline) }
                    Text(DurationText.heardAndLeft(duration: player.duration, place: player.elapsed, speed: player.speed))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: player.elapsed, total: max(player.duration, 1))
                HStack {
                    Text(DurationText.clock(player.elapsed))
                    Spacer()
                    Text(DurationText.clock(player.duration))
                }
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                if player.isPlaceOnDeviceOnly {
                    Text("Your place is saved on this device").font(.callout).foregroundStyle(.secondary)
                }
                MovedNotice(player: player)
                HStack(spacing: 30) {
                    Button("Previous Chapter", systemImage: "backward.end.fill") { player.previousChapter() }
                    SkipButton(player: player, isForward: false)
                    Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                        Task { await player.toggle() }
                    }
                    SkipButton(player: player, isForward: true)
                    Button("Next Chapter", systemImage: "forward.end.fill") { player.nextChapter() }
                }
                .labelStyle(.iconOnly)
                Menu("Speed \(SpeedMenu.label(player.speed))") {
                    Picker("Speed", selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
                        ForEach(BookSpeeds.choices, id: \.self) { Text(SpeedMenu.label($0)).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
            }
            .frame(width: 900)
        }
        .padding(80)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [tint, tint.mix(with: .black, by: 0.55)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
        .environment(\.colorScheme, .dark)
        .onPlayPauseCommand { Task { await player.toggle() } }
        .onExitCommand { dismiss() }
        .task(id: player.session?.libraryItemId) {
            guard let id = player.session?.libraryItemId else { return }
            if await CoverStore.shared.image(for: id, pixels: 1200, client: client, saved: nil) != nil {
                withAnimation(.easeInOut(duration: 0.6)) { tint = CoverStore.shared.tint(for: id) }
            }
        }
    }
}
