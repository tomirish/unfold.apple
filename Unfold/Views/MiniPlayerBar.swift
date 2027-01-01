import SwiftUI
import UnfoldKit

/// The current book, just above the tabs: how far it is, the skip back, and Play or Pause. Tap it
/// for Now Playing, or for the page of a book that isn't loaded: only Play starts the sound.
struct MiniPlayerBar: View {
    let book: CurrentBook
    let player: Player
    let client: ABSClient
    /// Nil where the book is only to be heard and there is nowhere to go.
    let open: (() -> Void)?
    @State private var isOpening = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.isBarCovered) private var isCovered
    @Environment(\.scenePhase) private var phase

    private var isLoaded: Bool { player.session?.libraryItemId == book.id }

    var body: some View {
        HStack(spacing: 10) {
            if let open {
                Button(action: open) { about.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isLoaded ? "Open Now Playing" : "Show Book")
                    .accessibilityValue("\(book.title), \(detail)")
                    .accessibilityShowsLargeContentViewer { Text("\(book.title)\n\(detail)") }
            } else {
                about.accessibilityElement(children: .combine)
            }
            HStack(spacing: 0) {
                if isLoaded {
                    SkipButton(player: player, isForward: false)
                        .frame(width: 40, height: 44)
                        .accessibilityShowsLargeContentViewer()
                }
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                    if isLoaded { Task { await player.toggle() } } else { start() }
                }
                .frame(width: 40, height: 44)
                .accessibilityShowsLargeContentViewer()
            }
            .labelStyle(.iconOnly)
            .font(.title3)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .disabled(isOpening)
        // The bar has one height: larger text would be cut off. At the largest sizes a long press shows it in the middle of the screen.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var about: some View {
        HStack(spacing: 10) {
            CoverView(bookID: book.id, client: client, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                SlidingText(text: book.title, isStill: isStill).font(.footnote.weight(.semibold))
                // The bar is clear glass: the system's gray is lost over a bright cover.
                SlidingText(text: detail, isStill: isStill).font(.caption2).foregroundStyle(.primary.opacity(0.8)).monospacedDigit()
                ProgressView(value: book.heard).scaleEffect(y: 0.5)
            }
        }
    }

    /// Nobody sees it move, or the listener wants nothing to.
    private var isStill: Bool { reduceMotion || hasVoiceOver || isCovered || phase != .active }

    /// How far the book is, or why Play did nothing.
    private var detail: String { player.failure(of: book.id).map(WidgetBook.short) ?? book.line }

    private func start() {
        isOpening = true
        Task {
            await player.play(book.id)
            isOpening = false
        }
    }
}

extension EnvironmentValues {
    /// The player or a page lies over the small bar.
    @Entry var isBarCovered = false
}

/// A line that slides sideways once in a while where it is too long for its room, and is cut off with an ellipsis where it
/// is to be `isStill`. One that fits never moves.
struct SlidingText: View {
    let text: String
    let isStill: Bool
    @State private var room: CGFloat = 0
    @State private var length: CGFloat = 0
    @State private var isAway = false

    private static let gap: CGFloat = 40, pointsPerSecond: CGFloat = 30
    private var slides: Bool { !isStill && length > room + 0.5 }

    /// What starts it anew.
    private struct Run: Equatable {
        let text: String
        let slides: Bool
        let length: CGFloat
    }

    var body: some View {
        line
            .opacity(slides ? 0 : 1)
            // The room is measured on the line that is cut, which what slides can't widen.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .background(alignment: .leading) {
                line.fixedSize().hidden().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { length = $0 }
            }
            .overlay(alignment: .leading) {
                if slides {
                    // The second comes to where the first began, and nobody sees them change places.
                    HStack(spacing: Self.gap) {
                        line
                        line
                    }
                    .fixedSize()
                    .offset(x: isAway ? -(length + Self.gap) : 0)
                    .accessibilityHidden(true)
                }
            }
            .clipped()
            .task(id: Run(text: text, slides: slides, length: length)) {
                isAway = false
                guard slides else { return }
                do {
                    try await Task.sleep(for: .seconds(2))
                    while true {
                        let time = Double((length + Self.gap) / Self.pointsPerSecond)
                        withAnimation(.linear(duration: time)) { isAway = true }
                        try await Task.sleep(for: .seconds(time))
                        withTransaction(Transaction(animation: nil)) { isAway = false }
                        try await Task.sleep(for: .seconds(6))
                    }
                } catch {}
            }
    }

    private var line: some View { Text(text).lineLimit(1) }
}

/// The book the small bar above the tabs is about: the one loaded, or else the one heard last. Nil
/// before any book was started.
struct CurrentBook: Equatable {
    let id: String
    let title: String
    /// "9 h 55 min left".
    let left: String
    /// "91% · 1 h 18 min left".
    let line: String
    /// How much of the book was heard, 0 to 1.
    let heard: Double

    /// The book the bar is about.
    @MainActor static func id(player: Player, library: LibraryModel) -> String? {
        player.session?.libraryItemId ?? library.continueListening.first?.id
    }

    /// The one the player beside the list shows. A book just heard to its end stays there until another plays.
    @MainActor static func idInPlayer(player: Player, library: LibraryModel) -> String? {
        player.session == nil ? player.finished?.libraryItemId ?? library.continueListening.first?.id : player.session?.libraryItemId
    }

    @MainActor init?(player: Player, library: LibraryModel) {
        guard let id = Self.id(player: player, library: library) else { return nil }
        self.init(id: id, player: player, library: library)
    }

    /// The same of any book in progress. Only the one in the player follows the player's time.
    @MainActor init?(id: String, player: Player, library: LibraryModel) {
        self.id = id
        if let session = player.session, session.libraryItemId == id {
            title = session.displayTitle ?? ""
            left = DurationText.left(duration: player.duration, place: player.elapsed, speed: player.speed)
            line = DurationText.heardAndLeft(duration: player.duration, place: player.elapsed, speed: player.speed)
            heard = min(1, player.elapsed / max(1, player.duration))
        } else if let book = library.continueListening.first(where: { $0.id == id }) {
            title = book.title
            left = library.leftText(for: book)
            let place = library.progress[book.id]?.currentTime ?? 0
            line = DurationText.heardAndLeft(duration: book.duration, place: place, speed: library.speed(of: id))
            heard = min(1, place / max(1, book.duration))
        } else {
            return nil
        }
    }
}
