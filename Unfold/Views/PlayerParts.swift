import SwiftUI
import UnfoldKit

/// What opens beside the player, or over it as a sheet.
enum PlayerPanel: String, CaseIterable, Identifiable {
    case details, chapters, bookmarks, history, sleep, upNext

    var id: String { rawValue }
    var title: String {
        switch self {
        case .details: "Details"
        case .chapters: "Chapters"
        case .bookmarks: "Bookmarks"
        case .history: "Playback History"
        case .sleep: "Sleep Timer"
        case .upNext: "Up Next"
        }
    }
    var symbol: String {
        switch self {
        case .details: "info.circle"
        case .chapters: "list.bullet"
        case .bookmarks: "bookmark"
        case .history: "clock.arrow.circlepath"
        case .sleep: "moon"
        case .upNext: "text.line.first.and.arrowtriangle.forward"
        }
    }

    /// Whether it can take the cover's place in a window of this size that stands up. The buttons need some
    /// 350 points, more at the largest text sizes. Details are a text to read, which wants the whole height.
    /// Beside the list a shorter one will do, as on an open Duo: a sheet would lie over both halves and the fold.
    func fitsCoversPlace(in space: CGSize, textSize: DynamicTypeSize, isBesideList: Bool = false) -> Bool {
        self != .details && space.height >= space.width && space.height >= (isBesideList ? 540 : 740) && !textSize.isAccessibilitySize
    }
}

/// The skip buttons, with the length from Settings in the symbol and in the name.
struct SkipButton: View {
    let player: Player
    let isForward: Bool

    private var seconds: Int { isForward ? player.settings.skipForward : player.settings.skipBack }

    var body: some View {
        Button("\(isForward ? "Forward" : "Back") \(seconds) Seconds", systemImage: "go\(isForward ? "forward" : "backward").\(seconds)") {
            if isForward { player.skipForward() } else { player.skipBack() }
        }
    }
}

/// Says that playing moved to where another device had got to, with the way back.
struct MovedNotice: View {
    let player: Player

    var body: some View {
        if let from = player.movedFrom {
            let what = Text("Moved to where another device got to")
            let back = Button { player.goBack() } label: {
                Text("Go Back to \(DurationText.clock(from))").bold().multilineTextAlignment(.leading)
            }
            ViewThatFits(in: .horizontal) {
                HStack {
                    what
                    back
                }
                VStack(alignment: .leading, spacing: 6) {
                    what
                    back
                }
            }
            .font(.footnote)
        }
    }
}

/// How the book plays: its speed, and Voice Boost.
struct SpeedMenu: View {
    let player: Player
    /// With its name, for the player's strip.
    var isLarge = false
    /// Of a book that is not loaded yet.
    var waiting: Double?

    var body: some View {
        Menu {
            Toggle("Voice Boost", systemImage: "waveform", isOn: Binding(get: { player.hasVoiceBoost }, set: { player.setVoiceBoost($0) }))
            Picker("Speed", selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
                ForEach(BookSpeeds.choices, id: \.self) { value in
                    Text(Self.label(value)).tag(value)
                }
            }
            .pickerStyle(.inline)
        } label: {
            if isLarge {
                Label { Text("Speed") } icon: { Text(Self.label(waiting ?? player.speed)).fontWeight(.semibold).monospacedDigit() }
            } else {
                Text(Self.label(waiting ?? player.speed)).font(.subheadline.weight(.semibold)).monospacedDigit()
            }
        }
        .accessibilityLabel("Speed")
        .accessibilityValue(Self.label(waiting ?? player.speed) + (player.hasVoiceBoost ? ", Voice Boost" : ""))
    }

    static func label(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }
}

struct SleepMenu: View {
    let player: Player
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Menu {
            Button("Off") { player.setSleep(.off) }
            ForEach([5, 10, 15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) Minutes") { player.setSleep(.remaining(Double(minutes * 60))) }
            }
            // At the largest sizes a menu would break "Chapter" in two.
            Button(size.isAccessibilitySize ? "End of\nChapter" : "End of Chapter") { player.sleepAtEndOfChapter() }
                .disabled(player.chapters.isEmpty)
        } label: {
            Label(label, systemImage: player.sleep == .off ? "moon" : "moon.fill")
                .font(.subheadline)
        }
        .accessibilityLabel("Sleep Timer")
    }

    private var label: String {
        switch player.sleep {
        case .off: "Sleep"
        case .remaining(let left): DurationText.clock(left)
        case .endOfChapter: "End of Chapter"
        }
    }
}
