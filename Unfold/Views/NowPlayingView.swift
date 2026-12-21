import AVKit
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

/// Now Playing, laid out as the Duo Player Mockup: unfolded, the cover fills the left half and the
/// controls the right; Details, Chapters and Bookmarks open in the right pane with the player
/// squeezed to the left. Folded, one column, and the panels open as sheets.
struct NowPlayingView: View {
    let player: Player
    let client: ABSClient
    let toSidebar: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @State private var panel: PlayerPanel?
    @State private var bookmarks: BookmarksModel?

    init(player: Player, client: ABSClient, panel: PlayerPanel? = nil, toSidebar: (() -> Void)? = nil) {
        self.player = player
        self.client = client
        self.toSidebar = toSidebar
        _panel = State(initialValue: panel)
    }

    var body: some View {
        NavigationStack {
            Group {
                if width == .regular {
                    HStack(spacing: 0) {
                        if let panel {
                            PlayerControls(player: player, client: client, bookmarks: bookmarks, panel: $panel, compact: true)
                                .frame(maxWidth: .infinity)
                            Divider()
                            PanelView(panel: panel, player: player, client: client, bookmarks: bookmarks)
                                .frame(maxWidth: .infinity)
                        } else {
                            if let id = player.session?.libraryItemId {
                                CoverView(bookID: id, client: client, size: 420)
                                    .shadow(radius: 16, y: 10)
                                    .frame(maxWidth: .infinity)
                            }
                            PlayerControls(player: player, client: client, bookmarks: bookmarks, panel: $panel, compact: false)
                                .frame(maxWidth: 520)
                                .frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 24) {
                            if let id = player.session?.libraryItemId {
                                CoverView(bookID: id, client: client, size: 300).shadow(radius: 16, y: 10)
                            }
                            PlayerControls(player: player, client: client, bookmarks: bookmarks, panel: $panel, compact: false)
                        }
                        .padding()
                    }
                    .sheet(item: $panel) { shown in
                        NavigationStack {
                            PanelView(panel: shown, player: player, client: client, bookmarks: bookmarks)
                                .navigationTitle(shown.title)
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .confirmationAction) { Button("Done") { panel = nil } }
                                }
                        }
                        .presentationDetents([.medium, .large])
                    }
                }
            }
            .task(id: player.session?.libraryItemId) {
                guard let id = player.session?.libraryItemId else { return }
                let model = BookmarksModel(bookID: id, api: client)
                bookmarks = model
                await model.load()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "chevron.down") { dismiss() }
                }
                if width == .regular, let toSidebar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Show Library Beside the Player", systemImage: "sidebar.left") {
                            dismiss()
                            toSidebar()
                        }
                    }
                }
            }
        }
    }
}

/// Title, scrubber, transport, speed, sleep timer, bookmark, and the panel buttons.
struct PlayerControls: View {
    let player: Player
    let client: ABSClient
    let bookmarks: BookmarksModel?
    @Binding var panel: PlayerPanel?
    let compact: Bool
    @State private var scrubbing: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 20) {
            if compact, let id = player.session?.libraryItemId {
                CoverView(bookID: id, client: client, size: 180).frame(maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let chapter = player.chapter {
                    Text(chapter.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text(player.session?.displayTitle ?? "").font(compact ? .title3.bold() : .title2.bold())
                Text(player.session?.displayAuthor ?? "").foregroundStyle(.secondary)
            }
            scrubber
            transport
            HStack {
                SpeedMenu(player: player)
                Spacer()
                SleepMenu(player: player)
                Spacer()
                Button("Add Bookmark", systemImage: "bookmark") {
                    Task { await addBookmark() }
                }
                .disabled(bookmarks == nil)
                .labelStyle(.titleAndIcon)
                .font(.subheadline)
                Spacer()
                RoutePicker().frame(width: 44, height: 44)
            }
            HStack(spacing: 10) {
                ForEach(PlayerPanel.allCases) { kind in
                    Button(kind.title, systemImage: kind.symbol) { panel = panel == kind ? nil : kind }
                        .buttonStyle(.bordered)
                        .tint(panel == kind ? .accentColor : .secondary)
                }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity)
            if let failure = player.failure { Text(failure).foregroundStyle(.red) }
        }
        .padding()
    }

    private var scrubber: some View {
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
            .accessibilityAdjustableAction { direction in
                player.skip(by: direction == .increment ? 30 : -30)
            }
            HStack {
                Text(DurationText.clock(scrubbing ?? player.elapsed))
                Spacer()
                Text(DurationText.length(player.remainingAtSpeed) + " left")
                Spacer()
                Text("-" + DurationText.clock(player.duration - (scrubbing ?? player.elapsed)))
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        HStack {
            Button("Previous Chapter", systemImage: "backward.end.fill") { player.previousChapter() }
                .disabled(player.chapters.isEmpty)
            Spacer()
            Button("Back 15 Seconds", systemImage: "gobackward.15") { player.skip(by: -15) }
                .font(.title)
            Spacer()
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill") {
                Task { await player.toggle() }
            }
            .font(.system(size: compact ? 52 : 64))
            Spacer()
            Button("Forward 30 Seconds", systemImage: "goforward.30") { player.skip(by: 30) }
                .font(.title)
            Spacer()
            Button("Next Chapter", systemImage: "forward.end.fill") { player.nextChapter() }
                .disabled(player.chapters.isEmpty)
        }
        .labelStyle(.iconOnly)
    }

    private func addBookmark() async {
        guard let bookmarks else { return }
        await bookmarks.add(at: player.elapsed, title: BookmarksModel.defaultTitle(at: player.elapsed, chapters: player.chapters))
    }

    private func spoken(_ seconds: Double) -> String {
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .wide)
        return "\(Duration.seconds(seconds).formatted(style)) of \(Duration.seconds(player.duration).formatted(style))"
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

/// AirPlay and other outputs.
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
