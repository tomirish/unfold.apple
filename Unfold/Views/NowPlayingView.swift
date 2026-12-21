import AVKit
import SwiftUI
import UnfoldKit

/// Now Playing. Folded, one column; unfolded on the Duo, the cover fills the left half and the
/// controls the right (the Duo Player Mockup's full-width player).
struct NowPlayingView: View {
    let player: Player
    let client: ABSClient
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @State private var scrubbing: Double?

    var body: some View {
        NavigationStack {
            Group {
                if width == .regular {
                    HStack(spacing: 40) {
                        cover(size: 420)
                        controls.frame(maxWidth: 520)
                    }
                } else {
                    VStack(spacing: 24) {
                        cover(size: 300)
                        controls
                    }
                }
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "chevron.down") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private func cover(size: CGFloat) -> some View {
        if let id = player.session?.libraryItemId {
            CoverView(bookID: id, client: client, size: size).shadow(radius: 16, y: 10)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(player.session?.displayTitle ?? "").font(.title2.bold())
                Text(player.session?.displayAuthor ?? "").foregroundStyle(.secondary)
            }
            VStack(spacing: 6) {
                Slider(value: Binding(get: { scrubbing ?? player.elapsed }, set: { scrubbing = $0 }),
                       in: 0...max(player.duration, 1), step: 1) { editing in
                    if !editing, let target = scrubbing {
                        player.seek(to: target)
                        scrubbing = nil
                    }
                }
                .accessibilityLabel("Position")
                .accessibilityValue(spoken(scrubbing ?? player.elapsed))
                HStack {
                    Text(DurationText.clock(scrubbing ?? player.elapsed))
                    Spacer()
                    Text("-" + DurationText.clock(player.duration - (scrubbing ?? player.elapsed)))
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Back 15 Seconds", systemImage: "gobackward.15") { player.skip(by: -15) }
                    .font(.title)
                Spacer()
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill") {
                    Task { await player.toggle() }
                }
                .font(.system(size: 64))
                Spacer()
                Button("Forward 30 Seconds", systemImage: "goforward.30") { player.skip(by: 30) }
                    .font(.title)
                Spacer()
            }
            .labelStyle(.iconOnly)
            RoutePicker().frame(width: 44, height: 44).frame(maxWidth: .infinity)
            if let failure = player.failure { Text(failure).foregroundStyle(.red) }
        }
    }

    private func spoken(_ seconds: Double) -> String {
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .wide)
        return "\(Duration.seconds(seconds).formatted(style)) of \(Duration.seconds(player.duration).formatted(style))"
    }
}

/// AirPlay and other outputs.
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
