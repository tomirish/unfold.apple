import AVKit
import SwiftUI
import UnfoldKit

/// Now Playing, laid out as the Duo Player Mockup: unfolded, the cover fills the left half and the
/// controls the right; Details, Chapters and Bookmarks open in the right pane with the player
/// squeezed to the left. Folded, one column, and the panels open as sheets. Folding or unfolding
/// keeps the open panel: a pane becomes a sheet and back. The background takes the cover's colour.
struct NowPlayingView: View {
    let player: Player
    let client: ABSClient
    let toSidebar: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.downloadStore) private var store
    @Environment(\.displayScale) private var scale
    @State private var panel: PlayerPanel?
    @State private var bookmarks: BookmarksModel?
    @State private var tint = CoverStore.plum
    @Namespace private var fold

    init(player: Player, client: ABSClient, panel: PlayerPanel? = nil, toSidebar: (() -> Void)? = nil) {
        self.player = player
        self.client = client
        self.toSidebar = toSidebar
        _panel = State(initialValue: panel)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                if width == .regular {
                    HStack(spacing: 0) {
                        if let panel {
                            PlayerControls(player: player, client: client, bookmarks: bookmarks, panel: $panel, compact: true)
                                .frame(maxWidth: .infinity)
                            Divider()
                            PanelView(panel: panel, player: player, client: client, bookmarks: bookmarks)
                                .frame(maxWidth: .infinity)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        } else {
                            if let id = player.session?.libraryItemId {
                                CoverView(bookID: id, client: client,
                                          size: max(120, min(space.size.width / 2 - 64, space.size.height - 48)))
                                    .matchedGeometryEffect(id: "cover", in: fold)
                                    .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            ScrollView {
                                PlayerControls(player: player, client: client, bookmarks: bookmarks, panel: $panel, compact: false)
                                    .matchedGeometryEffect(id: "controls", in: fold)
                                    .frame(maxWidth: 520)
                                    .frame(minHeight: space.size.height)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 24) {
                            if let id = player.session?.libraryItemId {
                                CoverView(bookID: id, client: client, size: max(120, min(space.size.width - 48, 360)))
                                    .matchedGeometryEffect(id: "cover", in: fold)
                                    .shadow(color: .black.opacity(0.45), radius: 20, y: 12)
                            }
                            PlayerControls(player: player, client: client, bookmarks: bookmarks, panel: $panel, compact: false)
                                .matchedGeometryEffect(id: "controls", in: fold)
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
            .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.18), value: width)
            .animation(reduceMotion ? nil : .smooth, value: panel)
            .background {
                LinearGradient(colors: [tint, tint.mix(with: .black, by: 0.55)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
            .environment(\.colorScheme, .dark)
            .task(id: player.session?.libraryItemId) {
                guard let id = player.session?.libraryItemId else { return }
                let model = BookmarksModel(bookID: id, api: client)
                bookmarks = model
                if await CoverStore.shared.image(for: id, pixels: Int(360 * scale), client: client, saved: store) != nil {
                    let found = CoverStore.shared.tint(for: id)
                    if reduceMotion { tint = found } else { withAnimation(.easeInOut(duration: 0.6)) { tint = found } }
                }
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
            .toolbarBackground(.hidden, for: .navigationBar)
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
    @AppStorage("progressScope") private var scope = ProgressScope.book
    @ScaledMetric(relativeTo: .largeTitle) private var playSize: CGFloat = 64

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
        .sensoryFeedback(.success, trigger: bookmarks?.bookmarks.count ?? 0) { old, new in new > old }
    }

    private var scrubber: some View {
        let span = player.span(scope)
        let here = min(max(scrubbing ?? player.elapsed, span.lowerBound), span.upperBound)
        return VStack(spacing: 6) {
            Slider(value: Binding(get: { here }, set: { scrubbing = $0 }), in: span, step: 1) { editing in
                if !editing, let target = scrubbing {
                    player.seek(to: target)
                    scrubbing = nil
                }
            }
            .accessibilityLabel(scope == .chapter ? "Position in chapter" : "Position")
            .accessibilityValue(spoken(here - span.lowerBound, of: span.upperBound - span.lowerBound))
            .accessibilityAdjustableAction { direction in
                player.skip(by: direction == .increment ? 30 : -30)
            }
            HStack {
                Text(DurationText.clock(here - span.lowerBound))
                Spacer()
                Button {
                    scope = scope == .book ? .chapter : .book
                } label: {
                    Text(scope == .chapter && player.chapter != nil
                         ? "Chapter, " + DurationText.clock((span.upperBound - here) / player.speed) + " left"
                         : DurationText.length(player.remainingAtSpeed) + " left")
                }
                .buttonStyle(.plain)
                .accessibilityHint(scope == .book ? "Shows the chapter instead" : "Shows the whole book instead")
                Spacer()
                Text("-" + DurationText.clock(span.upperBound - here))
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
            .font(.system(size: compact ? playSize * 0.8 : playSize))
            .sensoryFeedback(.impact(weight: .medium), trigger: player.isPlaying)
            Spacer()
            Button("Forward 30 Seconds", systemImage: "goforward.30") { player.skip(by: 30) }
                .font(.title)
            Spacer()
            Button("Next Chapter", systemImage: "forward.end.fill") { player.nextChapter() }
                .disabled(player.chapters.isEmpty)
        }
        .labelStyle(.iconOnly)
        .sensoryFeedback(.selection, trigger: player.chapterIndex)
    }

    private func addBookmark() async {
        guard let bookmarks else { return }
        await bookmarks.add(at: player.elapsed, title: BookmarksModel.defaultTitle(at: player.elapsed, chapters: player.chapters))
    }

    private func spoken(_ seconds: Double, of total: Double) -> String {
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .wide)
        return "\(Duration.seconds(seconds).formatted(style)) of \(Duration.seconds(total).formatted(style))"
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
