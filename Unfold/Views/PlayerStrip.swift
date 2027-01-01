import AVKit
import SwiftUI
import UnfoldKit

/// The buttons under Play, in one strip folded like a paper.
enum StripPart: Int, CaseIterable {
    case speed, sleep, chapters, upNext, airPlay

    var panel: PlayerPanel? {
        switch self {
        case .speed, .airPlay: nil
        case .sleep: .sleep
        case .chapters: .chapters
        case .upNext: .upNext
        }
    }

    /// Drawn in the accent: its panel is open, or it changes how or where the book plays now.
    func isOn(speed: Double, boost: Bool, sleep: SleepTimer, isElsewhere: Bool, open: PlayerPanel?) -> Bool {
        switch self {
        case .speed: speed != 1 || boost
        case .sleep: sleep != .off || open == .sleep
        case .airPlay: isElsewhere
        default: open == panel
        }
    }
}

/// Speed, sleep timer, chapters, Up Next and AirPlay: five in a row with the word under the symbol, or the
/// symbols alone. Where a word would not fit whole there are three above two, and at the largest sizes a row
/// for each; there the words always show.
///
/// A view of its own that does not read the place in the book: a menu that is drawn again while it is open
/// can lose the choice under the finger.
struct PlayerStrip: View {
    let player: Player
    @Binding var panel: PlayerPanel?
    /// The speed of a book that is not loaded yet.
    var waitingSpeed: Double?
    /// Whether the sound goes to another output than this device's own speaker.
    @State private var isElsewhere = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize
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
            if new == nil { focused = StripPart.allCases.first { $0.panel != nil && $0.panel == old } }
        }
        .followsRoute($isElsewhere)
    }

    private var hasWords: Bool { player.settings.hasButtonWords || textSize.isAccessibilitySize }

    private func strip(columns: Int) -> some View {
        StripLayout(columns: columns) {
            ForEach(StripPart.allCases, id: \.self) { part in
                button(part)
                    .menuStyle(.button)
                    #if os(macOS)
                    .menuIndicator(.hidden)
                    #endif
                    .buttonStyle(StripButtonStyle(index: part.rawValue, isRow: columns == 1, hasWords: hasWords,
                                                  isOn: part.isOn(speed: waitingSpeed ?? player.speed, boost: player.hasVoiceBoost, sleep: player.sleep,
                                                                  isElsewhere: isElsewhere, open: panel)))
                    .accessibilityFocused($focused, equals: part)
                    .accessibilityAddTraits(part.panel != nil && part.panel == panel ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func button(_ part: StripPart) -> some View {
        switch part {
        case .speed: SpeedMenu(player: player, isLarge: true, waiting: waitingSpeed)
        case .sleep: SleepButton(player: player, hasWords: hasWords) { toggle(.sleep) }
        case .chapters: list(.chapters)
        case .upNext: list(.upNext)
        case .airPlay: AirPlayButton()
        }
    }

    private func list(_ kind: PlayerPanel) -> some View {
        Button(kind.title, systemImage: kind.symbol) { toggle(kind) }.accessibilityLabel(kind.title)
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
    let hasWords: Bool
    let isOn: Bool
    @Environment(\.accent) private var accent
    @Environment(\.colorScheme) private var look
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(StripLabel(isRow: isRow, hasWords: hasWords))
            .foregroundStyle(isOn ? accent : .primary)
            // As little as this: "Chapters" in larger text fills a fifth of a folded Duo.
            .padding(.horizontal, isRow ? 20 : 1)
            .padding(.vertical, 6)
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: isRow ? 44 : hasWords ? 62 : 48, maxHeight: .infinity)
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
    let hasWords: Bool

    func makeBody(configuration: Configuration) -> some View {
        let layout = isRow ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 3))
        layout {
            configuration.icon.font(isRow ? .caption : .title3).frame(minHeight: 24)
            if hasWords { configuration.title.font(.caption) }
        }
        .lineLimit(1)
        // Only in the narrowest window at the largest size: there is no layout left to go to.
        .minimumScaleFactor(isRow ? 0.7 : 1)
        .frame(maxWidth: isRow ? .infinity : nil, alignment: .leading)
    }
}

/// Drawn as the buttons beside it, under the system's own button, which takes the tap.
struct AirPlayButton: View {
    #if os(macOS)
    @Environment(AppModel.self) private var app
    #endif

    var body: some View {
        Button("AirPlay", systemImage: "airplay.audio") {}
            .accessibilityHidden(true)
            .overlay {
                #if os(macOS)
                RoutePicker(speaker: app.speaker).accessibilityLabel("AirPlay")
                #else
                RoutePicker()
                #endif
            }
    }
}

/// The system's button for AirPlay and other outputs, as large as the part of the strip it lies on, which
/// draws the symbol.
#if os(macOS)
struct RoutePicker: NSViewRepresentable {
    /// The Mac routes one player, and not all of the app's sound.
    let speaker: AVPlayer?

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        for state in [AVRoutePickerView.ButtonState.normal, .normalHighlighted, .active, .activeHighlighted] {
            view.setRoutePickerButtonColor(.clear, for: state)
        }
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) { view.player = speaker }
}
#else
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = .clear
        view.activeTintColor = .clear
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}

    static var isElsewhere: Bool { isElsewhere(AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)) }

    static func isElsewhere(_ outputs: [AVAudioSession.Port]) -> Bool {
        outputs.contains { $0 != .builtInSpeaker && $0 != .builtInReceiver }
    }
}
#endif

extension View {
    /// Whether the sound goes to another output than this device's own speaker.
    func followsRoute(_ isElsewhere: Binding<Bool>) -> some View { modifier(RouteFollower(isElsewhere: isElsewhere)) }
}

private struct RouteFollower: ViewModifier {
    @Binding var isElsewhere: Bool
    #if os(macOS)
    @Environment(AppModel.self) private var app
    #endif

    func body(content: Content) -> some View {
        content.task {
            #if os(macOS)
            guard let speaker = app.speaker else { return }
            for await isAway in speaker.publisher(for: \.isExternalPlaybackActive).values { isElsewhere = isAway }
            #else
            let changes = NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification).map { _ in }
            isElsewhere = RoutePicker.isElsewhere
            for await _ in changes { isElsewhere = RoutePicker.isElsewhere }
            #endif
        }
    }
}
