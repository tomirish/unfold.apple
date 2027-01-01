import SwiftUI
import UnfoldKit

/// The slider of the player, with its times and, but for the Mac's bar, the chapter and how far the book is above it.
/// It goes over the chapter playing, or over the whole book when it has no chapters. What is left is told at the
/// listener's speed.
struct ChapterSlider: View {
    let player: Player
    /// Shown while nothing is loaded.
    var waiting: WaitingBook?
    var compact = false
    /// On the Mac, in the bar along the bottom: one line, with the times at its ends.
    var isInBar = false
    /// Without them it is for the Mac's mini player, which has the chapter above its buttons.
    var hasLines = true
    @State private var scrub: Scrub?
    #if os(macOS)
    @State private var isHeld = false
    #else
    @GestureState private var isHeld = false
    #endif
    @Environment(\.dynamicTypeSize) private var textSize

    /// A finger on the slider: the place under it, and the stretch the slider had when it was put
    /// there. The sound may run into the next chapter meanwhile; the slider waits for the finger.
    private struct Scrub {
        let span: ClosedRange<Double>
        let isChapter: Bool
        let place: Double
        /// Counts the slider's reports, the same place told again too.
        let report: Int
    }

    /// The slider rests once this stays the same.
    private struct Movement: Equatable {
        let report: Int?
        let isHeld: Bool
    }

    var body: some View {
        let isChapter = scrub?.isChapter ?? (player.chapterSpan != nil)
        let span = scrub?.span ?? player.chapterSpan ?? 0...max(duration, 1)
        let here = min(max(scrub?.place ?? elapsed, span.lowerBound), span.upperBound)
        let slider = slider(at: here, in: span, isChapter: isChapter)
        let start = DurationText.clock(here - span.lowerBound), end = "-" + DurationText.clock(timeLeft(from: here, to: span.upperBound))
        Group {
            if isInBar {
                HStack(spacing: 10) {
                    Text(start)
                    slider
                    if player.settings.isBarLocked { lock }
                    Text(end)
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if hasLines { lines(isChapter ? player.chapters.index(at: span.lowerBound).map { player.chapters[$0].title } : nil) }
                    slider
                    times(from: start, to: end)
                }
            }
        }
        .onChange(of: player.session?.libraryItemId) { scrub = nil }
    }

    /// After a flick the slider glides on, and it doesn't always tell when that is over; at its
    /// end it tells many times. So the player moves once the finger is off and the slider rests.
    /// A locked bar only shows: no thumb to take hold of.
    private func slider(at here: Double, in span: ClosedRange<Double>, isChapter: Bool) -> some View {
        control(Binding(get: { here }, set: {
            scrub = Scrub(span: span, isChapter: isChapter, place: $0, report: (scrub?.report ?? 0) + 1)
        }), in: span)
            .sliderThumbVisibility(player.settings.isBarLocked ? .hidden : .automatic)
            .disabled(waiting != nil)
            .allowsHitTesting(!player.settings.isBarLocked)
            .task(id: Movement(report: scrub?.report, isHeld: isHeld)) {
                guard scrub != nil, !isHeld else { return }
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { letGo() }
            }
            // The player was closed before the slider had come to rest.
            .onDisappear { letGo() }
            .accessibilityLabel(isChapter ? "Position in chapter" : "Position")
            .accessibilityValue(spoken(here - span.lowerBound, of: span.upperBound - span.lowerBound))
            .accessibilityAdjustableAction { direction in
                if direction == .increment { player.skipForward() } else { player.skipBack() }
            }
    }

    /// The Mac's slider keeps the pointer's drag to itself, and tells when it begins and ends.
    private func control(_ place: Binding<Double>, in span: ClosedRange<Double>) -> some View {
        #if os(macOS)
        Slider(value: place, in: span) { isHeld = $0 }
        #else
        Slider(value: place, in: span)
            .simultaneousGesture(DragGesture(minimumDistance: 0).updating($isHeld) { _, held, _ in held = true })
        #endif
    }

    /// Over the slider: the chapter, and under it how far the whole book is, the same in every window.
    private func lines(_ chapter: String?) -> some View {
        let book = DurationText.heardAndLeft(duration: duration, place: scrub?.place ?? elapsed, speed: waiting?.speed ?? player.speed)
        return VStack(alignment: .leading, spacing: 2) {
            if let chapter {
                Text(chapter).font(.subheadline.weight(.semibold)).lineLimit(compact && !textSize.isAccessibilitySize ? 1 : nil)
            }
            Text(book)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel("Book")
                .accessibilityValue(book)
        }
        .playerTitle()
    }

    /// Under the slider.
    private func times(from start: String, to end: String) -> some View {
        HStack {
            Text(start)
            Spacer()
            if player.settings.isBarLocked { lock }
            Spacer()
            Text(end)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .font(.footnote.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private var lock: some View { Image(systemName: "lock.fill").accessibilityLabel("Progress bar locked") }

    private var elapsed: Double { waiting?.place ?? player.elapsed }
    private var duration: Double { waiting?.duration ?? player.duration }
    private func timeLeft(from place: Double, to end: Double) -> Double {
        waiting.map { max(0, end - place) / $0.speed } ?? player.timeLeft(from: place, to: end)
    }

    private func letGo() {
        guard let scrub else { return }
        self.scrub = nil
        player.slide(to: scrub.place, in: scrub.isChapter ? scrub.span : nil)
    }

    private func spoken(_ seconds: Double, of total: Double) -> String {
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .wide)
        return "\(Duration.seconds(seconds).formatted(style)) of \(Duration.seconds(total).formatted(style))"
    }
}
