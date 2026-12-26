import SwiftUI
import UnfoldKit

/// The buttons under Play, in one strip folded like a paper.
enum StripPart: Int, CaseIterable {
    case speed, sleep, chapters, bookmarks, upNext

    var panel: PlayerPanel? {
        switch self {
        case .speed: nil
        case .sleep: .sleep
        case .chapters: .chapters
        case .bookmarks: .bookmarks
        case .upNext: .upNext
        }
    }

    /// Drawn in the accent: its panel is open, or it changes how the book plays now.
    func isOn(speed: Double, boost: Bool, sleep: SleepTimer, open: PlayerPanel?) -> Bool {
        switch self {
        case .speed: speed != 1 || boost
        case .sleep: sleep != .off || open == .sleep
        default: open == panel
        }
    }
}

/// Speed, sleep timer, chapters, bookmarks and Up Next: five in a row with the word under the symbol. Where
/// a word would not fit whole there are three above two, and at the largest sizes a row for each.
///
/// A view of its own that does not read the place in the book: a menu that is drawn again while it is open
/// can lose the choice under the finger.
struct PlayerStrip: View {
    let player: Player
    @Binding var panel: PlayerPanel?
    let compact: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @AccessibilityFocusState private var focused: StripPart?

    private static let shape = RoundedRectangle(cornerRadius: 22)

    var body: some View {
        let _ = Redraws.count("PlayerStrip")
        ViewThatFits(in: .horizontal) {
            strip(columns: 5)
            strip(columns: 3)
            strip(columns: 1)
        }
        .clipShape(Self.shape)
        .overlay { if contrast == .increased { Self.shape.strokeBorder(.primary, lineWidth: 1) } }
        // VoiceOver goes back to the button of a panel that was closed.
        .onChange(of: panel) { old, new in
            if new == nil { focused = StripPart.allCases.first { $0.panel == old } }
        }
    }

    private func strip(columns: Int) -> some View {
        StripLayout(columns: columns) {
            ForEach(StripPart.allCases, id: \.self) { part in
                button(part)
                    .menuStyle(.button)
                    .buttonStyle(StripButtonStyle(index: part.rawValue, isRow: columns == 1, height: compact ? 56 : 76,
                                                  isOn: part.isOn(speed: player.speed, boost: player.hasVoiceBoost, sleep: player.sleep,
                                                                  open: panel)))
                    .accessibilityFocused($focused, equals: part)
                    .accessibilityAddTraits(part.panel != nil && part.panel == panel ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func button(_ part: StripPart) -> some View {
        switch part {
        case .speed: SpeedMenu(player: player, isLarge: true)
        case .sleep: SleepButton(player: player) { toggle(.sleep) }
        case .chapters: Button("Chapters", systemImage: PlayerPanel.chapters.symbol) { toggle(.chapters) }
        case .bookmarks: Button("Bookmarks", systemImage: PlayerPanel.bookmarks.symbol) { toggle(.bookmarks) }
        case .upNext: Button("Up Next", systemImage: PlayerPanel.upNext.symbol) { toggle(.upNext) }
        }
    }

    private func toggle(_ kind: PlayerPanel) { panel = panel == kind ? nil : kind }
}

/// Parts of one width and one height that fill the strip. What is left for a last row is shared by its parts.
struct StripLayout: Layout {
    let columns: Int

    /// The widest part sets the width of all, so `ViewThatFits` takes this only if every word is whole.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let part = Self.largest(subviews.map { $0.sizeThatFits(.unspecified) })
        let rows = (subviews.count + columns - 1) / columns
        return CGSize(width: proposal.width ?? part.width * CGFloat(columns), height: part.height * CGFloat(rows))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, Self.frames(subviews.count, columns: columns, in: bounds)) {
            view.place(at: frame.origin, proposal: ProposedViewSize(frame.size))
        }
    }

    static func largest(_ sizes: [CGSize]) -> CGSize {
        CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
    }

    static func frames(_ count: Int, columns: Int, in bounds: CGRect) -> [CGRect] {
        let height = bounds.height / CGFloat((count + columns - 1) / columns)
        return (0..<count).map { index in
            let row = index / columns
            let width = bounds.width / CGFloat(min(columns, count - row * columns))
            return CGRect(x: bounds.minX + CGFloat(index % columns) * width, y: bounds.minY + CGFloat(row) * height,
                          width: width, height: height)
        }
    }
}

/// One part: the symbol above the word, or beside it in a row of its own. Every other part turns away from
/// the light.
struct StripButtonStyle: ButtonStyle {
    let index: Int
    let isRow: Bool
    let height: CGFloat
    let isOn: Bool
    @Environment(\.accent) private var accent
    @Environment(\.colorScheme) private var look
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(StripLabel(isRow: isRow))
            .foregroundStyle(isOn ? accent : .primary)
            // As little as this: "Bookmarks" fills a fifth of the smallest iPhone.
            .padding(.horizontal, isRow ? 20 : 1)
            .padding(.vertical, 6)
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: isRow ? 44 : height, maxHeight: .infinity)
            .background { fold }
            .overlay(alignment: isRow ? .top : .leading) {
                if contrast == .increased, index > 0 {
                    Rectangle().fill(.primary).frame(width: isRow ? nil : 1, height: isRow ? 1 : nil)
                }
            }
            .opacity(configuration.isPressed ? 0.5 : 1)
            .contentShape(.rect)
    }

    private var fold: some View {
        let strength = look == .dark ? 1 : 0.4
        let shades = index.isMultiple(of: 2) ? [0.30, 0.23] : [0.19, 0.26]
        return LinearGradient(colors: shades.map { (isOn ? accent : .primary).opacity($0 * strength) },
                              startPoint: isRow ? .top : .leading, endPoint: isRow ? .bottom : .trailing)
    }
}

private struct StripLabel: LabelStyle {
    let isRow: Bool

    func makeBody(configuration: Configuration) -> some View {
        let layout = isRow ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 5))
        layout {
            configuration.icon.font(isRow ? .caption : .title3).frame(minHeight: 24)
            configuration.title.font(.caption)
        }
        .lineLimit(1)
        // Only in the narrowest window at the largest size: there is no layout left to go to.
        .minimumScaleFactor(isRow ? 0.7 : 1)
        .frame(maxWidth: isRow ? .infinity : nil, alignment: .leading)
    }
}
