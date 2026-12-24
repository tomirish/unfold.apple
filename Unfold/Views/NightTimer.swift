import SwiftUI
import UnfoldKit

/// What Profile has about the sleep timer that starts by itself. The Mac does not have it.
struct NightTimerRows: View {
    @AppStorage(SleepSettings.nightKey) private var isOn = false
    @AppStorage(SleepSettings.nightFromKey) private var from = 1320
    @AppStorage(SleepSettings.nightUntilKey) private var until = 360
    @AppStorage(SleepSettings.nightMinutesKey) private var minutes = 30

    var body: some View {
        Section("At Night") {
            Toggle(isOn: $isOn.animation()) {
                Text("Start by Itself")
                Text("When a book plays between these hours. Not with CarPlay. A car with only Bluetooth looks like a speaker: there it does start.")
            }
            if isOn {
                time("From", $from)
                time("Until", $until)
                Picker("Stop After", selection: $minutes) {
                    ForEach(SleepSettings.nightLengths, id: \.self) { Text(Self.label($0)).tag($0) }
                }
            }
        }
    }

    /// Minutes from midnight, in a time zone where every day has all of them.
    private func time(_ title: String, _ minutes: Binding<Int>) -> some View {
        DatePicker(title, selection: Binding {
            Date(timeIntervalSince1970: Double(minutes.wrappedValue * 60))
        } set: {
            minutes.wrappedValue = Int($0.timeIntervalSince1970) / 60 % 1440
        }, displayedComponents: .hourAndMinute)
        .environment(\.timeZone, .gmt)
    }

    static func label(_ minutes: Int) -> String { minutes == 0 ? "End of the Chapter" : "\(minutes) Minutes" }
}

/// Says in the player that the sleep timer started by itself, for eight seconds from then, with a way to
/// turn it off for the night. Dark in light mode too, as all of the player.
struct NightNotice: View {
    let player: Player
    /// In the player's bar, or under it with the words on lines of their own.
    var isInBar = true
    @State private var shown: NightStart?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accent) private var accent

    var body: some View {
        ZStack {
            if let shown {
                Group {
                    if isInBar {
                        HStack(spacing: 10) {
                            words(shown)
                                .lineLimit(1)
                                // Between the two buttons of a small phone's bar there is just too little room for it.
                                .minimumScaleFactor(0.75)
                            turnOff
                        }
                        .padding(.horizontal, 14)
                        .background(.regularMaterial, in: .capsule)
                    } else {
                        VStack(alignment: .leading) {
                            words(shown)
                            turnOff
                        }
                        .padding()
                        .background(.regularMaterial, in: .rect(cornerRadius: 16))
                        .padding(.horizontal)
                        .playerTitle()
                    }
                }
                .accessibilityElement(children: .contain)
                .transition(.opacity)
            }
        }
        // The bar measures its middle once, mostly before there is anything to say: it has its room all the time.
        .frame(idealWidth: isInBar ? 340 : nil, maxWidth: isInBar ? .infinity : nil, minHeight: isInBar ? 44 : nil)
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : .smooth, value: shown)
        .task(id: player.nightStart) {
            shown = nil
            guard let start = player.nightStart else { return }
            let left = 8 - Date().timeIntervalSince(start.at)
            guard left > 0 else { return }
            shown = start
            AccessibilityNotification.Announcement("Sleep timer on, \(Self.reason(for: start))").post()
            try? await Task.sleep(for: .seconds(left))
            if !Task.isCancelled { shown = nil }
        }
    }

    private func words(_ start: NightStart) -> some View {
        VStack(alignment: .leading) {
            Text("Sleep timer on").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            Text(Self.reason(for: start)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var turnOff: some View {
        Button("Turn Off") { player.setSleep(.off) }
            .font(.subheadline.bold())
            .tint(accent)
            .frame(minHeight: 44)
    }

    static func reason(for start: NightStart, locale: Locale = .current) -> String {
        let length = start.minutes == 0 ? "This chapter" : "\(start.minutes) minutes"
        return "\(length), it's after \(clock(start.from, locale: locale))"
    }

    /// 10 PM, 10:30 PM or 22:00, as the phone writes the time.
    private static func clock(_ minutes: Int, locale: Locale) -> String {
        let is24Hours = [.zeroToTwentyThree, .oneToTwentyFour].contains(locale.hourCycle)
        let time = Date.FormatStyle(locale: locale, timeZone: .gmt).hour()
        return Date(timeIntervalSince1970: Double(minutes * 60)).formatted(minutes % 60 == 0 && !is24Hours ? time : time.minute())
    }
}
