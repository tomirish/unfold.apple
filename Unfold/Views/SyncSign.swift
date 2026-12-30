import SwiftUI
import UnfoldKit

/// On top of Home while the server hasn't got everything heard on this device: a quiet word, and a tap says more.
/// At the largest text the word is in the sheet only.
///
/// It comes and goes by fading itself, on glass of its own. The bar's animation takes the button beside it away
/// for a third of a second too.
struct SyncSign: View {
    let sign: SyncModel.Sign
    let isLeaving: Bool
    let library: LibraryModel
    /// Told from outside: a bar never says that the text is at its largest.
    let hasWords: Bool
    let open: () -> Void
    @Environment(AppModel.self) private var app
    @State private var isIn = false

    var body: some View {
        let _ = Redraws.count("SyncSign")
        if let sync = app.sync {
            Button(action: open) {
                // No Label: a bar shows only the symbol of one.
                HStack(spacing: 6) {
                    SyncSymbol(sign: sign)
                    if hasWords { Text(sign.word).font(.subheadline.weight(.semibold)) }
                }
                .foregroundStyle(sign.color)
            }
            // As high as the round button beside it.
            .frame(minWidth: 44, minHeight: 44)
            .glassEffect(.regular.interactive(), in: .capsule)
            .animation(.easeInOut) { $0.opacity(isIn && !isLeaving ? 1 : 0) }
            .onAppear { isIn = true }
            .accessibilityLabel(SyncStatus(app: app, sync: sync, library: library).spoken)
            .accessibilityHint("Shows more about it")
        }
    }
}

/// Tells Home which sign to show. A view of its own, so that Home is drawn again only for another sign.
struct SyncWatch: View {
    let library: LibraryModel
    @Binding var shown: SyncModel.Sign
    @Binding var isLeaving: Bool
    @Environment(AppModel.self) private var app
    @State private var steady = SteadySign()

    var body: some View {
        if let sync = app.sync {
            Color.clear
                .accessibilityHidden(true)
                .follows(SyncStatus(app: app, sync: sync, library: library).sign, as: $steady)
                .onChange(of: steady.shown) { _, now in
                    guard now == .allThere else {
                        shown = now
                        return withAnimation(.easeInOut) { isLeaving = false }
                    }
                    withAnimation(.easeInOut) { isLeaving = true } completion: {
                        // Unless something came up meanwhile.
                        guard isLeaving else { return }
                        shown = .allThere
                        isLeaving = false
                    }
                }
        }
    }
}

/// In Profile, at any time: all is there, or what Home says, with how much waits.
struct SyncRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    @State private var steady = SteadySign()
    @State private var isOpen = false

    var body: some View {
        if let sync = app.sync, let library = app.library, let client = app.client {
            let status = SyncStatus(app: app, sync: sync, library: library)
            ProfileRow(title: "Sync", symbol: "arrow.triangle.2.circlepath") { isOpen = true } value: {
                HStack(spacing: 6) {
                    // At the largest text the words need all the room.
                    if !type.isAccessibilitySize { SyncSymbol(sign: steady.shown).foregroundStyle(steady.shown.color) }
                    Text(status.line(for: steady.shown))
                }
            }
            .accessibilityLabel("Sync")
            .accessibilityValue(status.spoken)
            // What it is when the page comes up is not news.
            .onAppear { steady = SteadySign(status.sign) }
            .follows(status.sign, as: $steady)
            .sheet(isPresented: $isOpen) { SyncSheet(sync: sync, library: library, client: client) }
        }
    }
}

private extension View {
    func follows(_ sign: SyncModel.Sign, as steady: Binding<SteadySign>) -> some View {
        task(id: sign) {
            while let wait = steady.wrappedValue.follow(sign) {
                try? await Task.sleep(for: wait)
                if Task.isCancelled { return }
            }
        }
    }
}

/// The arrows turn while something is sent.
private struct SyncSymbol: View {
    let sign: SyncModel.Sign
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        Image(systemName: sign.symbol)
            .symbolEffect(.rotate, options: .repeat(.continuous), isActive: sign == .syncing && !isStill)
    }
}

extension SyncModel.Sign {
    var symbol: String {
        switch self {
        case .allThere: "checkmark.circle"
        case .syncing: "arrow.triangle.2.circlepath"
        case .offline: "wifi.slash"
        case .waiting: "arrow.up.circle"
        case .refused: "exclamationmark.circle"
        }
    }

    var word: String {
        switch self {
        case .allThere: "All on your server"
        case .syncing: "Syncing…"
        case .offline: "Offline"
        case .waiting: "Waiting"
        case .refused: "Not Synced"
        }
    }

    /// Gray for what goes by itself later: with no signal in the car nothing is wrong.
    var color: Color {
        let color: UIColor = switch self {
        case .allThere: .systemGreen
        case .syncing, .offline, .waiting: .systemGray
        case .refused: .systemRed
        }
        // The system's own for more contrast: the usual ones are too pale for a small word or a thin line on the bar.
        return Color(uiColor: UIColor { mode in color.resolvedColor(with: mode.modifyingTraits { $0.accessibilityContrast = .high }) })
    }
}

/// A button on top of Home, a shape of its own. A folded Duo would put a round one at its side, and one with
/// words at the bottom.
struct HomeBarItem<Content: View>: ToolbarContent {
    @ViewBuilder let content: Content

    var body: some ToolbarContent {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            ToolbarItem(placement: .topBarTrailing) { content }.axisBehavior(.horizontalOnly)
        } else {
            ToolbarItem(placement: .topBarTrailing) { content }
        }
        #else
        ToolbarItem(placement: .topBarTrailing) { content }
        #endif
    }
}

/// What the sign, the row in Profile and the sheet say.
@MainActor
struct SyncStatus {
    let state: SyncModel.State
    let sign: SyncModel.Sign
    let waiting: Double
    let refused: Int
    let isSignInNeeded: Bool

    init(app: AppModel, sync: SyncModel, library: LibraryModel) {
        // The server that wants a new sign-in is there: the box on Home says so.
        let isAway = library.error != nil && !app.signInNeeded
        self.init(state: sync.state(isServerAway: isAway), sign: sync.sign(isServerAway: isAway, isSignInNeeded: app.signInNeeded),
                  waiting: sync.secondsWaiting, refused: sync.refused.count, isSignInNeeded: app.signInNeeded)
    }

    init(state: SyncModel.State, sign: SyncModel.Sign, waiting: Double, refused: Int, isSignInNeeded: Bool) {
        self.state = state
        self.sign = sign
        self.waiting = waiting
        self.refused = refused
        self.isSignInNeeded = isSignInNeeded
    }

    private static var device: String { UIDevice.current.localizedModel }

    /// In Profile: "Offline · 25 min".
    func line(for sign: SyncModel.Sign) -> String {
        guard sign == .offline || sign == .waiting, waiting > 0 else { return sign.word }
        return "\(sign.word) · \(DurationText.short(waiting))"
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
            SyncSymbol(sign: status.sign)
                .font(.largeTitle)
                .foregroundStyle(status.sign.color)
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
