import SwiftUI
import UnfoldKit

/// On top of Home: whether the server has everything heard on this device. A tap says more. Each state has
/// its own shape and words, so none hangs on its color; at the largest text the words are in the sheet only.
struct SyncSign: View {
    let library: LibraryModel
    let client: ABSClient
    /// Told from outside: a bar never says that the text is at its largest.
    let hasWords: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.accent) private var accent
    @State private var isOpen = false

    var body: some View {
        let _ = Redraws.count("SyncSign")
        if let sync = app.sync {
            let status = SyncStatus(app: app, sync: sync, library: library)
            Button { isOpen = true } label: {
                // No Label: a bar shows only the symbol of one.
                HStack(spacing: 6) {
                    Image(systemName: status.symbol)
                    if let word = status.word, hasWords { Text(word).font(.subheadline.weight(.semibold)) }
                }
                .foregroundStyle(status.color(accent))
            }
            .accessibilityLabel(status.spoken)
            .accessibilityHint("Shows more about it")
            .sheet(isPresented: $isOpen) { SyncSheet(sync: sync, library: library, client: client) }
        }
    }
}

/// A button on top of Home, a shape of its own. A folded Duo would put a round one at its side, and one with
/// words at the bottom. The last one is pinned: a bar shows one pinned item and drops any other.
struct HomeBarItem<Content: View>: ToolbarContent {
    var isLast = false
    @ViewBuilder let content: Content

    var body: some ToolbarContent {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            ToolbarItem(placement: isLast ? .topBarPinnedTrailing : .topBarTrailing) { content }.axisBehavior(.horizontalOnly)
        } else {
            ToolbarItem(placement: .topBarTrailing) { content }
        }
        #else
        ToolbarItem(placement: .topBarTrailing) { content }
        #endif
    }
}

/// What the sign and its sheet say.
@MainActor
struct SyncStatus {
    let state: SyncModel.State
    let waiting: Double
    let refused: Int
    let isSignInNeeded: Bool

    init(app: AppModel, sync: SyncModel, library: LibraryModel) {
        // The server that wants a new sign-in is there: the box on Home says so.
        self.init(state: sync.state(isServerAway: library.error != nil && !app.signInNeeded), waiting: sync.secondsWaiting,
                  refused: sync.refused.count, isSignInNeeded: app.signInNeeded)
    }

    init(state: SyncModel.State, waiting: Double, refused: Int, isSignInNeeded: Bool) {
        self.state = state
        self.waiting = waiting
        self.refused = refused
        self.isSignInNeeded = isSignInNeeded
    }

    private static var device: String { UIDevice.current.localizedModel }

    var symbol: String {
        switch state {
        case .allThere: "checkmark.circle"
        case .sending: "arrow.triangle.2.circlepath"
        case .waiting: "arrow.up.circle"
        case .noServer: "wifi.slash"
        case .refused: "exclamationmark.circle"
        }
    }

    func color(_ accent: Color) -> Color {
        switch state {
        case .allThere, .refused: .secondary
        case .sending, .noServer: .primary
        case .waiting: accent
        }
    }

    /// Beside the shape. None for the quiet ones.
    var word: String? {
        switch state {
        case .allThere, .refused: nil
        case .sending: "Sending"
        case .waiting: waiting > 0 ? DurationText.short(waiting) : "Waiting"
        case .noServer: "No Server"
        }
    }

    var title: String {
        switch state {
        case .allThere: "All on your server"
        case .sending: "Sending"
        case .waiting: waiting > 0 ? "\(DurationText.length(waiting)) still to send" : "Still to send"
        case .noServer: "Can't reach your server"
        case .refused: refused == 1 ? "1 book not taken" : "\(refused) books not taken"
        }
    }

    var detail: String {
        switch state {
        case .allThere: "Everything you heard on this \(Self.device) has arrived."
        case .sending: "What you heard on this \(Self.device) is on its way to your server."
        case .waiting where isSignInNeeded: "Safe on this \(Self.device). It goes once you sign in again."
        case .waiting: "Safe on this \(Self.device). It goes by itself as soon as your server answers."
        case .noServer: "Nothing waits to be sent, but Home may be old. Pull down on Home to try again."
        case .refused: "Everything else you heard on this \(Self.device) has arrived."
        }
    }

    /// The whole sentence, for VoiceOver.
    var spoken: String {
        switch state {
        case .allThere: "Everything you heard is on your server"
        case .sending: "Sending what you heard to your server"
        case .waiting: "\(waiting > 0 ? DurationText.spoken(waiting) : "Something") still to send to your server, safe on this \(Self.device)"
        case .noServer: "Can't reach your server. Nothing waits to be sent, but Home may be old"
        case .refused: "Your server won't take the listening of \(refused == 1 ? "1 book" : "\(refused) books"), safe on this \(Self.device)"
        }
    }
}

struct SyncSheet: View {
    let sync: SyncModel
    let library: LibraryModel
    let client: ABSClient
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let status = SyncStatus(app: app, sync: sync, library: library)
        NavigationStack {
            List {
                Section { head(status).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
                if !sync.waiting.isEmpty {
                    Section { ForEach(sync.waiting) { row($0) } }
                }
                if !sync.refused.isEmpty {
                    Section {
                        ForEach(sync.refused) { row($0) }
                    } header: {
                        Text("Not Taken by Your Server")
                    } footer: {
                        Text("They may have been deleted there, or this account can't open them now. The listening is safe on this device, and Unfold tries again once a day.")
                    }
                }
                if let last = sync.lastSynced {
                    Section { LabeledContent("Last synced") { Text(Self.time(last)) } }
                }
                if !sync.waiting.isEmpty, !app.signInNeeded {
                    Section { again.disabled(sync.isTrying || status.state == .sending).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle("Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        // Try Again is in sight on a folded Duo too.
        .presentationDetents(size.isAccessibilitySize ? [.large] : [sync.waiting.isEmpty ? .medium : .fraction(0.7), .large])
        // The gray lines are hard to read with covers behind them.
        .presentationBackground(Color(.systemGroupedBackground))
    }

    private func head(_ status: SyncStatus) -> some View {
        RowStack(spacing: 14) {
            Image(systemName: status.symbol)
                .font(.largeTitle)
                .foregroundStyle(status.color(accent))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.title).font(.title3.bold())
                Text(status.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 4)
    }

    private func row(_ book: UnsentBook) -> some View {
        HStack(spacing: 12) {
            CoverView(bookID: book.id, client: client, size: 36)
            RowStack {
                Text(book.title).frame(maxWidth: .infinity, alignment: .leading)
                // Moved, or finished, with nothing heard.
                Text(book.seconds > 0 ? DurationText.length(book.seconds) : "Place").foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var again: some View {
        Button { Task { await app.trySyncAgain() } } label: {
            Text(sync.isTrying ? "Trying" : "Try Again").onAccent().frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    /// "Today at 7:52 AM"
    private static func time(_ date: Date) -> String {
        let words = DateFormatter()
        words.doesRelativeDateFormatting = true
        words.dateStyle = .medium
        words.timeStyle = .short
        return words.string(from: date)
    }
}
