import SwiftUI
import UnfoldKit
import WidgetKit

/// Every size of the widget. The Home Screen's take their colour from the cover, as Now Playing
/// does, and look the same day and night; a tinted or clear Home Screen, StandBy and the Lock
/// Screen take the card away and put in their own.
struct BookWidgetView: View {
    let entry: BookEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.showsWidgetContainerBackground) private var hasCard
    @Environment(\.dynamicTypeSize) private var type

    private var tint: Color { entry.cover?.tint ?? CoverTint.plum }

    var body: some View {
        Group {
            if let book = entry.content?.book {
                switch family {
                case .accessoryCircular: RoundBook(book: book)
                case .accessoryRectangular: WideBook(book: book)
                case .systemSmall where (!hasCard && mode != .accented) || type.isAccessibilitySize: BigTimeBook(book: book, cover: entry.cover, tint: tint)
                case .systemSmall: SmallBook(book: book, cover: entry.cover, tint: tint)
                default: MediumBook(book: book, cover: entry.cover, tint: tint)
                }
            } else {
                NoBook(content: entry.content)
            }
        }
        // Beyond this a widget has no room for whole words.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .containerBackground(for: .widget) {
            LinearGradient(colors: [tint, tint.mix(with: .black, by: 0.55)], startPoint: .top, endPoint: .bottom)
        }
        .environment(\.colorScheme, .dark)
        .widgetURL(entry.content?.book.flatMap { WidgetLink.url(for: $0.id) })
    }
}

/// The cover, square, as large as its place. The mark stands in when there is none, or when the
/// person hides what is private while the phone is locked.
struct CoverImage: View {
    let cover: Cover?
    @Environment(\.redactionReasons) private var reasons

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let cover, !reasons.contains(.privacy) {
                    // A book's cover keeps its colours on a tinted Home Screen.
                    Image(decorative: cover.image, scale: 1).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
                        .privacySensitive()
                } else {
                    Rectangle().fill(.quaternary).overlay { Mark().fill(.secondary).padding(20) }.unredacted()
                }
            }
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

/// The title or the author, which are private: words of the same kind stand in for them, not a grey bar.
struct PrivateText: View {
    let text: String
    let instead: String
    @Environment(\.redactionReasons) private var reasons

    var body: some View {
        if reasons.contains(.privacy) { Text(instead).unredacted() } else { Text(text).privacySensitive() }
    }

    static func title(_ book: WidgetBook) -> PrivateText { PrivateText(text: book.title, instead: "Your book") }
    static func author(_ book: WidgetBook) -> PrivateText { PrivateText(text: book.author, instead: "Audiobook") }
}

/// Time left, or for five minutes why the book didn't play. Dimmed while a button is at work.
struct TimeLeft: View {
    let book: WidgetBook

    /// On two lines it breaks before "left", never inside the time.
    private var left: String { DurationText.length(book.remaining).replacing(" ", with: "\u{00A0}") + " left" }

    var body: some View {
        Text(book.failure ?? left).monospacedDigit().invalidatableContent()
    }
}

/// Play or Pause: white with the card's colour on it, or see-through where the system colours it.
struct PlayButton: View {
    let book: WidgetBook
    let tint: Color
    /// The width of a round button with no word on it.
    var round: CGFloat?
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.redactionReasons) private var reasons

    private var word: String { book.isPlaying ? "Pause" : book.place > 0 ? "Resume" : "Play" }
    private var symbol: String { book.isPlaying ? "pause.fill" : "play.fill" }

    var body: some View {
        Group {
            if book.isPlaying { Button(intent: PauseBookIntent()) { label } } else { Button(intent: PlayBookIntent(bookID: book.id)) { label } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(reasons.contains(.privacy) ? word : "\(word) \(book.title)")
    }

    private var label: some View {
        Group {
            if let round {
                Image(systemName: symbol).font(.system(size: round * 0.42)).frame(width: round, height: round)
            } else {
                Label(word, systemImage: symbol)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize()
                    .padding(.horizontal, 16)
                    .frame(minHeight: 34)
            }
        }
        .foregroundStyle(mode == .fullColor ? tint : .white)
        .background(.white.opacity(mode == .fullColor ? 1 : 0.22), in: .capsule)
        .contentShape(.capsule)
    }
}

private struct SmallBook: View {
    let book: WidgetBook
    let cover: Cover?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CoverImage(cover: cover)
            HStack(spacing: 6) {
                TimeLeft(book: book)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PlayButton(book: book, tint: tint, round: 40)
            }
        }
    }
}

private struct MediumBook: View {
    let book: WidgetBook
    let cover: Cover?
    let tint: Color

    var body: some View {
        HStack(spacing: 14) {
            CoverImage(cover: cover)
            ViewThatFits(in: .vertical) {
                words(hasAuthor: true)
                words(hasAuthor: false)
                largest
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func words(hasAuthor: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            PrivateText.title(book).font(.headline).lineLimit(2)
            if hasAuthor { PrivateText.author(book).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            TimeLeft(book: book).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            HStack(alignment: .bottom) {
                PlayButton(book: book, tint: tint)
                Spacer()
                Mark().fill(.white.opacity(0.7)).frame(width: 22, height: 18).accessibilityHidden(true)
            }
        }
    }

    /// The largest text: a title, and time left beside a round button.
    private var largest: some View {
        VStack(alignment: .leading, spacing: 4) {
            PrivateText.title(book).font(.headline).lineLimit(2).minimumScaleFactor(0.6)
            Spacer(minLength: 0)
            HStack {
                PlayButton(book: book, tint: tint, round: 44)
                TimeLeft(book: book).font(.subheadline).lineLimit(2).minimumScaleFactor(0.5)
            }
        }
    }
}

/// In StandBy, read from across the room, and with the largest text: time left gets the space.
private struct BigTimeBook: View {
    let book: WidgetBook
    let cover: Cover?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                CoverImage(cover: cover)
                Spacer()
                PlayButton(book: book, tint: tint, round: 48)
            }
            Spacer(minLength: 4)
            TimeLeft(book: book).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.4)
            PrivateText.title(book).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// On the Lock Screen: how much of the book was heard, around the time left.
private struct RoundBook: View {
    let book: WidgetBook

    var body: some View {
        Gauge(value: book.heard) {
            EmptyView()
        } currentValueLabel: {
            VStack(spacing: -2) {
                Text(book.hoursLeft).font(.headline).minimumScaleFactor(0.6)
                Text("left").font(.caption2)
            }
            .lineLimit(1)
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(book.left)
    }
}

private struct WideBook: View {
    let book: WidgetBook

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            PrivateText.title(book).font(.headline).lineLimit(1).widgetAccentable()
            TimeLeft(book: book).font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
            ProgressView(value: book.heard).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// No book to show: what to do about it, in words that are never hidden. A tap opens Unfold.
private struct NoBook: View {
    let content: WidgetContent?
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var type

    private var title: String {
        switch content {
        case .signedOut: "Signed out"
        case nil: "Your book"
        default: "Nothing started"
        }
    }
    private var hint: String {
        switch content {
        case .signedOut: "Tap to sign in"
        case nil: "Tap to open Unfold"
        default: "Tap to pick a book"
        }
    }

    var body: some View { words.unredacted() }

    @ViewBuilder private var words: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Mark().fill(.primary).padding(14)
            }
            .accessibilityElement()
            .accessibilityLabel(title)
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Text(title).font(.headline).widgetAccentable()
                Text(hint).font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 2) {
                if !type.isAccessibilitySize { Mark().fill(.white).frame(width: 40, height: 33).accessibilityHidden(true) }
                Spacer(minLength: 0)
                Text(title).font(.headline)
                Text(hint).font(.footnote).foregroundStyle(.secondary)
            }
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
