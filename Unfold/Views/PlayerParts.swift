import SwiftUI
import UnfoldKit

/// What opens beside the player: the book, its chapters, or its bookmarks.
enum PlayerPanel: String, CaseIterable, Identifiable {
    case details, chapters, bookmarks

    var id: String { rawValue }
    var title: String {
        switch self {
        case .details: "Details"
        case .chapters: "Chapters"
        case .bookmarks: "Bookmarks"
        }
    }
    var symbol: String {
        switch self {
        case .details: "info.circle"
        case .chapters: "list.bullet"
        case .bookmarks: "bookmark"
        }
    }
}

struct SpeedMenu: View {
    let player: Player

    var body: some View {
        Menu {
            Picker("Speed", selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
                ForEach(BookSpeeds.choices, id: \.self) { value in
                    Text(Self.label(value)).tag(value)
                }
            }
        } label: {
            Text(Self.label(player.speed)).font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .accessibilityLabel("Speed")
        .accessibilityValue(Self.label(player.speed))
    }

    static func label(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }
}

struct SleepMenu: View {
    let player: Player

    var body: some View {
        Menu {
            Button("Off") { player.setSleep(.off) }
            ForEach([5, 10, 15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) Minutes") { player.setSleep(.remaining(Double(minutes * 60))) }
            }
            Button("End of Chapter") { player.sleepAtEndOfChapter() }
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
