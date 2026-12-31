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

    private var tint: Color { entry.cover?.tint ?? CoverTint.unknown }

    var body: some View {
        Group {
            if let book = entry.content?.book {
                switch family {
                case .accessoryCircular: RoundBook(book: book)
                case .accessoryRectangular: WideBook(book: book)
                case .systemSmall where (!hasCard && mode != .accented) || type.isAccessibilitySize: BigTimeBook(book: book, cover: entry.cover, tint: tint)
                case .systemSmall: SmallBook(book: book, cover: entry.cover, tint: tint)
                case .systemLarge: LargeBook(book: book, cover: entry.cover, nextCovers: entry.nextCovers, tint: tint)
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
        .environment(\.buttonColor, entry.color?.dark.color)
        .widgetURL(entry.content?.book.flatMap { WidgetLink.url(for: $0.id) })
    }
}

extension EnvironmentValues {
    /// The color picked in the app, for Play. Nil leaves the button white.
    @Entry var buttonColor: Color?
}

/// The cover, square, as large as its place. The mark stands in when there is none, or when the
/// person hides what is private while the phone is locked.
struct CoverImage: View {
    let cover: CGImage?
    var corner: CGFloat = 10
    @Environment(\.redactionReasons) private var reasons

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let cover, !reasons.contains(.privacy) {
                    // A book's cover keeps its colours on a tinted Home Screen.
                    Image(decorative: cover, scale: 1).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
                        .privacySensitive()
                } else {
                    Rectangle().fill(.quaternary).overlay { Mark().fill(.secondary).padding(corner * 1.6) }.unredacted()
                }
            }
            .clipShape(.rect(cornerRadius: corner))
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
    private var left: String { DurationText.length(book.remaining).replacing(" ", with: "\u{00A0}") + (book.isBegun ? " left" : "") }

    var body: some View {
        Text(book.failure ?? left).monospacedDigit().invalidatableContent()
    }
}

/// Play or Pause: white with the card's colour on it, or in the color picked in the app, or see-through where the system colours it.
struct PlayButton: View {
    let book: WidgetBook
    let tint: Color
    /// The width of a round button with no word on it.
    var round: CGFloat?
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.redactionReasons) private var reasons
    @Environment(\.buttonColor) private var picked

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
        .foregroundStyle(mode != .fullColor ? .white : picked == nil ? tint : Shades.onDark.color)
        .background(mode == .fullColor ? picked ?? .white : .white.opacity(0.22), in: .capsule)
        .contentShape(.capsule)
    }
}

private struct SmallBook: View {
    let book: WidgetBook
    let cover: Cover?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CoverImage(cover: cover?.image)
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
            CoverImage(cover: cover?.image)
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

/// The book on top, and what plays after it. With larger text there are fewer of those, never half a one.
private struct LargeBook: View {
    let book: WidgetBook
    let cover: Cover?
    let nextCovers: [String: CGImage]
    let tint: Color

    private var next: [WidgetNext] { book.next ?? [] }

    var body: some View {
        if next.isEmpty {
            alone
        } else {
            ViewThatFits(in: .vertical) {
                ForEach((1...next.count).reversed(), id: \.self) { count in with(next.prefix(count)) }
                alone
            }
        }
    }

    private func with(_ next: ArraySlice<WidgetNext>) -> some View {
        // One or two follow the book closely, and leave what is free below them.
        let isShort = next.count < WidgetNext.most && next.count == self.next.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                CoverImage(cover: cover?.image).frame(width: 132)
                words.frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 10).frame(maxHeight: isShort ? 20 : nil)
            Text("Up Next").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 6)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(next) { NextBook(book: $0, cover: nextCovers[$0.id]) }
            }
            if isShort { Spacer(minLength: 0) }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            PrivateText.title(book).font(.headline).lineLimit(3)
            PrivateText.author(book).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            TimeLeft(book: book).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 6)
            PlayButton(book: book, tint: tint)
        }
    }

    /// Nothing follows, or nobody has said so yet: the book has the card to itself.
    private var alone: some View {
        VStack(alignment: .leading, spacing: 10) {
            CoverImage(cover: cover?.image)
            PrivateText.title(book).font(.headline).lineLimit(2).minimumScaleFactor(0.7)
            HStack {
                TimeLeft(book: book).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.6)
                Spacer()
                PlayButton(book: book, tint: tint)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// One of the books up next. A tap shows it in Unfold.
private struct NextBook: View {
    let book: WidgetNext
    let cover: CGImage?

    var body: some View {
        if let url = WidgetLink.url(for: book.id) { Link(destination: url) { row }.tint(.white) } else { row }
    }

    private var row: some View {
        HStack(spacing: 10) {
            CoverImage(cover: cover, corner: 6).frame(width: 40)
            VStack(alignment: .leading, spacing: 0) {
                PrivateText(text: book.title, instead: "A book").font(.subheadline.weight(.medium)).lineLimit(1)
                if !book.author.isEmpty { PrivateText(text: book.author, instead: "Audiobook").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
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
                CoverImage(cover: cover?.image)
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
                if book.isBegun { Text("left").font(.caption2) }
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
