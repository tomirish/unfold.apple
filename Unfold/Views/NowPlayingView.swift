import AVKit
import SwiftUI
import UnfoldKit

/// Now Playing, laid out as the Duo Player Mockup: unfolded, the cover fills the left half and the
/// controls the right; Details, Chapters and Bookmarks open in the right pane with the player
/// squeezed to the left. Folded, one column, and the panels open as sheets; a phone on its side has
/// the cover beside the controls too. Folding or unfolding keeps the open panel: a pane becomes a
/// sheet and back. The background takes the cover's colour, so everything on it is drawn as in dark
/// mode; the sheets lie on the system's own background and keep the system's look. A book heard to
/// its end offers Listen Again.
struct NowPlayingView: View {
    let player: Player
    let client: ABSClient
    let toSidebar: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.downloadStore) private var store
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var systemLook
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
                if player.session == nil {
                    if let book = player.finished {
                        FinishedBook(book: book, player: player, client: client)
                    } else {
                        ContentUnavailableView("Nothing Playing", systemImage: "headphones",
                                               description: player.failure.map { Text($0) })
                    }
                } else if width == .regular {
                    HStack(spacing: 0) {
                        if let panel {
                            PlayerColumn(player: player, client: client, bookmarks: bookmarks, panel: $panel, largestCover: 240, fold: fold)
                                .frame(maxWidth: .infinity)
                            Divider()
                            PanelView(panel: panel, player: player, client: client, bookmarks: bookmarks)
                                .frame(maxWidth: .infinity)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        } else {
                            sideBySide(in: space.size)
                        }
                    }
                } else {
                    Group {
                        if height == .compact {
                            HStack(spacing: 0) { sideBySide(in: space.size) }
                        } else {
                            PlayerColumn(player: player, client: client, bookmarks: bookmarks, panel: $panel, largestCover: 360, fold: fold)
                        }
                    }
                    .sheet(item: $panel) { shown in
                        NavigationStack {
                            PanelView(panel: shown, player: player, client: client, bookmarks: bookmarks)
                                .navigationTitle(shown.title)
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .confirmationAction) { Button("Done") { panel = nil } }
                                }
                                .barStays()
                        }
                        .presentationDetents([.medium, .large])
                        // Not the system's glass: it takes the player's colours, and in light
                        // mode the titles can't be read on them.
                        .presentationBackground(Color(.systemGroupedBackground))
                        .environment(\.colorScheme, systemLook)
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
            .onChange(of: player.finished != nil) { panel = nil }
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

    /// The cover on the left and the controls on the right, which scroll when they don't fit.
    @ViewBuilder private func sideBySide(in space: CGSize) -> some View {
        if let id = player.session?.libraryItemId {
            CoverView(bookID: id, client: client, size: max(120, min(space.width / 2 - 64, space.height - 48)))
                .matchedGeometryEffect(id: "cover", in: fold)
                .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        ScrollView {
            PlayerControls(player: player, client: client, bookmarks: bookmarks, panel: $panel, compact: height == .compact)
                .matchedGeometryEffect(id: "controls", in: fold)
                .frame(maxWidth: 520)
                .frame(minHeight: space.height)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity)
    }
}

/// The cover above the controls, in one column. The cover takes the room the controls leave, so the
/// whole player shows without scrolling; it scrolls when even a small cover does not fit.
struct PlayerColumn: View {
    let player: Player
    let client: ABSClient
    let bookmarks: BookmarksModel?
    @Binding var panel: PlayerPanel?
    let largestCover: CGFloat
    let fold: Namespace.ID
    @State private var controlsHeight: CGFloat = 380
    private static let gap: CGFloat = 12

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: Self.gap) {
                    if let id = player.session?.libraryItemId {
                        CoverView(bookID: id, client: client,
                                  size: Self.cover(in: space.size, beside: controlsHeight, largest: largestCover))
                            .matchedGeometryEffect(id: "cover", in: fold)
                            .shadow(color: .black.opacity(0.45), radius: 20, y: 12)
                    }
                    PlayerControls(player: player, client: client, bookmarks: bookmarks, panel: $panel,
                                   compact: space.size.height < 640)
                        .matchedGeometryEffect(id: "controls", in: fold)
                        .frame(maxWidth: 520)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
                }
                .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    static func cover(in space: CGSize, beside controls: CGFloat, largest: CGFloat) -> CGFloat {
        max(96, min(largest, space.width - 48, space.height - controls - 2 * gap))
    }
}

/// What is left when a book has been heard to its end.
struct FinishedBook: View {
    let book: PlaybackSession
    let player: Player
    let client: ABSClient
    @State private var isOpening = false

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: 14) {
                    CoverView(bookID: book.libraryItemId, client: client, size: max(96, min(320, space.size.width - 48, space.size.height - 260)))
                        .shadow(color: .black.opacity(0.45), radius: 20, y: 12)
                    Text(book.displayTitle ?? "").font(.title2.bold()).playerTitle()
                    Label("Finished", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    if let failure = player.failure { Text(failure).foregroundStyle(.red) }
                    Button {
                        isOpening = true
                        Task {
                            await player.play(book.libraryItemId)
                            isOpening = false
                        }
                    } label: {
                        if isOpening { ProgressView() } else { Label("Listen Again", systemImage: "arrow.counterclockwise") }
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color("OnAccent"))
                    .controlSize(.large)
                    .disabled(isOpening)
                }
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

extension View {
    /// Keeps the navigation bar, and Done in it, while the page scrolls: on a short screen the
    /// system would put it away.
    @ViewBuilder func barStays() -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) { toolbarMinimizationBehavior(.never, for: .navigationBar) } else { self }
        #else
        self
        #endif
    }

    /// Book and chapter titles stop growing where a long word would no longer fit on a line.
    func playerTitle() -> some View { dynamicTypeSize(...DynamicTypeSize.accessibility2) }
}

/// Title, scrubber, transport, speed, sleep timer, bookmark, and the panel buttons. Rows that don't
/// fit side by side, on a narrow screen or with large text, are laid out again to fit; no word is
/// ever broken in two.
struct PlayerControls: View {
    let player: Player
    let client: ABSClient
    let bookmarks: BookmarksModel?
    @Binding var panel: PlayerPanel?
    let compact: Bool
    @State private var scrubbing: Double?
    @State private var bookmarkProblem: String?
    /// The button says so for a moment after a bookmark was added.
    @State private var isBookmarked = false
    @Environment(\.verticalSizeClass) private var height
    @AppStorage("progressScope") private var scope = ProgressScope.book
    @ScaledMetric(relativeTo: .largeTitle) private var playSize: CGFloat = 64

    var body: some View {
        VStack(alignment: .leading, spacing: height == .compact ? 8 : compact ? 14 : 20) {
            VStack(alignment: .leading, spacing: 4) {
                if let chapter = player.chapter {
                    Text(chapter.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text(player.session?.displayTitle ?? "").font(compact ? .title3.bold() : .title2.bold())
                Text(player.session?.displayAuthor ?? "").foregroundStyle(.secondary)
            }
            .playerTitle()
            // Above the controls, which can fill the rest of the screen.
            if let failure = player.failure { Text(failure).foregroundStyle(.red) }
            if player.isPlaceOnDeviceOnly {
                Label("Your place is saved on this device", systemImage: "wifi.slash")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            MovedNotice(player: player)
            scrubber
            transport
            options
            panelButtons
        }
        .padding()
        // At its full height, or the times shrink to fit a screen that scrolls anyway.
        .fixedSize(horizontal: false, vertical: true)
        .sensoryFeedback(.success, trigger: bookmarks?.bookmarks.count ?? 0) { old, new in new > old }
        .alert("Couldn't Add the Bookmark", isPresented: Binding(get: { bookmarkProblem != nil }, set: { if !$0 { bookmarkProblem = nil } })) {
            Button("OK") {}
        } message: {
            Text(bookmarkProblem ?? "")
        }
    }

    private var options: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                SpeedMenu(player: player)
                Spacer()
                SleepMenu(player: player)
                Spacer()
                bookmarkButton.labelStyle(.titleAndIcon)
                Spacer()
                outputs
            }
            HStack {
                SpeedMenu(player: player)
                Spacer()
                SleepMenu(player: player)
                Spacer()
                bookmarkButton.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                Spacer()
                outputs
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SpeedMenu(player: player)
                    Spacer()
                    outputs
                }
                SleepMenu(player: player)
                bookmarkButton.labelStyle(.titleAndIcon)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }

    private var bookmarkButton: some View {
        Button(isBookmarked ? "Added" : "Add Bookmark", systemImage: isBookmarked ? "checkmark" : "bookmark") {
            Task { await addBookmark() }
        }
        .contentTransition(.symbolEffect(.replace))
        .disabled(bookmarks == nil)
        .font(.subheadline)
    }

    private var outputs: some View { RoutePicker().frame(width: 44, height: 44) }

    private var panelButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { ForEach(PlayerPanel.allCases) { panelButton($0) } }
            HStack(spacing: 10) { ForEach(PlayerPanel.allCases) { panelButton($0).labelStyle(.titleOnly) } }
            VStack(spacing: 10) { ForEach(PlayerPanel.allCases) { panelButton($0, isWide: true) } }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .font(.subheadline)
        .frame(maxWidth: .infinity)
    }

    private func panelButton(_ kind: PlayerPanel, isWide: Bool = false) -> some View {
        Button { panel = panel == kind ? nil : kind } label: {
            Label(kind.title, systemImage: kind.symbol).frame(maxWidth: isWide ? .infinity : nil)
        }
        .buttonStyle(.bordered)
        .tint(panel == kind ? .accentColor : .secondary)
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
            let done = Text(DurationText.clock(here - span.lowerBound))
            let toGo = Text("-" + DurationText.clock(span.upperBound - here))
            ViewThatFits(in: .horizontal) {
                HStack {
                    done
                    Spacer()
                    leftButton(span.upperBound - here)
                    Spacer()
                    toGo
                }
                VStack(spacing: 6) {
                    HStack {
                        done
                        Spacer()
                        toGo
                    }
                    leftButton(span.upperBound - here)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    /// Tap it to go between the whole book and the chapter.
    private func leftButton(_ seconds: Double) -> some View {
        Button {
            scope = scope == .book ? .chapter : .book
        } label: {
            Text(scope == .chapter && player.chapter != nil
                 ? "Chapter, " + DurationText.clock(seconds / player.speed) + " left"
                 : DurationText.length(player.remainingAtSpeed) + " left")
        }
        .buttonStyle(.plain)
        .accessibilityHint(scope == .book ? "Shows the chapter instead" : "Shows the whole book instead")
    }

    private var transport: some View {
        HStack {
            Button("Previous Chapter", systemImage: "backward.end.fill") { player.previousChapter() }
                .disabled(player.chapters.isEmpty)
                .frame(minWidth: 44, minHeight: 44)
            Spacer()
            Button("Back 15 Seconds", systemImage: "gobackward.15") { player.skip(by: -15) }
                .font(.title)
            Spacer()
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill") {
                Task { await player.toggle() }
            }
            .font(.system(size: min(playSize, 84) * (compact ? 0.8 : 1)))
            .sensoryFeedback(.impact(weight: .medium), trigger: player.isPlaying)
            Spacer()
            Button("Forward 30 Seconds", systemImage: "goforward.30") { player.skip(by: 30) }
                .font(.title)
            Spacer()
            Button("Next Chapter", systemImage: "forward.end.fill") { player.nextChapter() }
                .disabled(player.chapters.isEmpty)
                .frame(minWidth: 44, minHeight: 44)
        }
        .labelStyle(.iconOnly)
        // Icons only: beyond this the five no longer fit beside each other.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sensoryFeedback(.selection, trigger: player.chapterIndex)
    }

    private func addBookmark() async {
        guard let bookmarks else { return }
        let title = BookmarksModel.defaultTitle(at: player.elapsed, chapters: player.chapters)
        guard await bookmarks.add(at: player.elapsed, title: title) else {
            bookmarkProblem = bookmarks.error?.message
            return
        }
        AccessibilityNotification.Announcement("Bookmark added").post()
        isBookmarked = true
        try? await Task.sleep(for: .seconds(2))
        isBookmarked = false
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
