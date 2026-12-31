import SwiftUI
import UnfoldKit

/// The sleep timer. A tap on a choice starts it and closes the panel.
struct SleepPanel: View {
    let player: Player
    let close: () -> Void
    @AppStorage(SleepSettings.ownMinutesKey) private var ownMinutes = 20
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        PanelList {
            if let left = player.secondsToSleep { running(left) }
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: size.isAccessibilitySize ? 1 : 3)) {
                    ForEach(SleepRules.minutes, id: \.self) { minutes in
                        Button("\(minutes) min") { start { player.sleep(inMinutes: minutes) } }
                            .buttonStyle(.bordered)
                            .buttonSizing(.flexible)
                            .controlSize(.large)
                            .accessibilityLabel("\(minutes) Minutes")
                    }
                }
                Stepper(value: $ownMinutes, in: 5...SleepRules.ownMinutes.upperBound, step: 5) {
                    Button { start { player.sleep(inMinutes: ownMinutes) } } label: {
                        VStack(alignment: .leading) {
                            Text(DurationText.length(Double(ownMinutes * 60)))
                            Text("Your Own").font(.subheadline).foregroundStyle(Color.secondary)
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityHint("Starts the sleep timer")
                }
            } header: {
                Text("Time")
            } footer: {
                Text("Counts only while the book plays.").panelFooter()
            }
            if !player.chapterEnds().isEmpty { chapters }
        }
    }

    private func running(_ left: Double) -> some View {
        Section {
            Text(DurationText.clock(left))
                .font(.largeTitle.weight(.semibold))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Time left")
                .accessibilityValue(DurationText.clock(left))
                // The line under it goes all the way.
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            Button("Add 5 Minutes", systemImage: "plus") { player.addSleepTime() }
            Button("Turn Off", systemImage: "moon.zzz", role: .destructive) { player.setSleep(.off) }.tint(.red)
        }
    }

    private var chapters: some View {
        Section("End of a Chapter") {
            ForEach(player.chapterEnds()) { end in
                Button { start { player.sleep(atEndOf: end.count) } } label: {
                    TimedRow(seconds: end.secondsLeft) {
                        VStack(alignment: .leading) {
                            Text(Self.name(of: end))
                            Text(end.title).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .rowButton()
                .tint(.primary)
            }
        }
    }

    static func name(of end: ChapterEnd) -> String {
        switch end.count {
        case 1: "This Chapter"
        case 2: "Next Chapter"
        default: "\(end.count) Chapters"
        }
    }

    private func start(_ choose: () -> Void) {
        choose()
        close()
    }
}

/// The large button that opens it: with the time left while the timer runs, in the symbol's place where the
/// words are off.
struct SleepButton: View {
    let player: Player
    let hasWords: Bool
    let open: () -> Void

    var body: some View {
        let left = player.secondsToSleep.map(DurationText.clock)
        Button(action: open) {
            Label {
                Text(left ?? "Sleep")
            } icon: {
                if let left, !hasWords {
                    Text(left).font(.footnote.weight(.semibold))
                } else {
                    Image(systemName: left == nil ? "moon" : "moon.fill")
                }
            }
        }
        .monospacedDigit()
        .accessibilityLabel("Sleep Timer")
        .accessibilityValue(left.map { "\($0) left" } ?? "Off")
    }
}

/// What Settings has about sleep.
struct SleepSettingsRows: View {
    @AppStorage(SleepSettings.shakeKey) private var isShakeOn = true
    @AppStorage(SleepSettings.rewindKey) private var rewind = 30

    var body: some View {
        Toggle(isOn: $isShakeOn) {
            Text("Shake for 5 More Minutes")
            Text("In the last two minutes of the sleep timer")
        }
        ExplainedPicker(title: "Go Back After Sleep",
                        detail: "Play starts this much earlier. If “Rewind When You Come Back” goes back further, Play goes back that far instead.",
                        selection: $rewind) {
            ForEach(SleepSettings.rewinds, id: \.self) { Text(Self.label($0)).tag($0) }
        }
    }

    static func label(_ seconds: Int) -> String {
        switch seconds {
        case 0: "Off"
        case ..<60: "\(seconds) Seconds"
        case 60: "1 Minute"
        default: "\(seconds / 60) Minutes"
        }
    }
}
