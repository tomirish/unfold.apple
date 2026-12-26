import AVKit
import SwiftUI
import UnfoldKit

/// Now Playing, laid out by the shape of its window. A wide one that lies on its side has the cover
/// in the left half and the controls in the right; Details, Chapters and Bookmarks open in the right
/// pane with the player squeezed to the left. One that stands up, large or small, has a large cover
/// above the controls, and the panels open as sheets. On a large one a list takes the cover's place
/// instead, and the buttons stay in reach. A phone on its side has the cover beside the controls too.
/// Turning, folding or unfolding keeps the open panel: a pane becomes a sheet and back. The pane is there
/// again when the player is opened the next time (`KeptList`). The background
/// takes the cover's colour, so everything on it is drawn as in dark mode, and so is what opens from it:
/// lists, menus and questions. A book heard to its end offers Listen Again.
struct NowPlayingView: View {
    let player: Player
    let client: ABSClient
    let toSidebar: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accent) private var accent
    @Environment(AppModel.self) private var app
    @State private var panel: PlayerPanel?
    @State private var isOpening = true
    @State private var bookmarks: BookmarksModel?
    /// Whether the open list is in the cover's place, for the bar, which does not know the window's size.
    @State private var isListInPlace = false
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
                } else if width == .regular, space.size.width > space.size.height {
                    // An open Duo on its side has the bar's buttons at the right edge, and the list beside them.
                    let isBarAbove = space.safeAreaInsets.leading + space.safeAreaInsets.trailing == 0
                    HStack(spacing: 0) {
                        if let panel {
                            PlayerColumn(player: player, client: client, bookmarks: bookmarks, panel: $panel, largestCover: 240, fold: fold)
                                .frame(maxWidth: .infinity)
                            Divider()
                            VStack(spacing: 0) {
                                // Keeps the rows below the bar: a list that touches it goes on behind its button.
                                if isBarAbove { Divider() }
                                PanelView(panel: panel, player: player, client: client, bookmarks: bookmarks) { self.panel = nil }
                                    // The system leaves a margin only at the window's own edge.
                                    .contentMargins(.leading, isBarAbove ? 20 : nil, for: .scrollContent)
                            }
                            .background(Color(.systemGroupedBackground))
                            .frame(maxWidth: .infinity)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        } else {
                            sideBySide(in: space.size)
                        }
                    }
                    .modifier(KeptList(panel: $panel, isOpening: $isOpening, has: has))
                } else {
                    let listInPlace = listInPlace(in: space.size)
                    Group {
                        if height == .compact {
                            HStack(spacing: 0) { sideBySide(in: space.size) }
                        } else {
                            PlayerColumn(player: player, client: client, bookmarks: bookmarks, panel: $panel,
                                         largestCover: width == .regular ? 800 : 360, fold: fold, listInPlace: listInPlace)
                        }
                    }
                    // Over the tabs the player is drawn once without a size before it gets its shape.
                    .onChange(of: space.size != .zero, initial: true) { _, isLaidOut in if isLaidOut { isOpening = false } }
                    .sheet(item: Binding(get: { listInPlace == nil ? panel : nil }, set: { if !isListInPlace { panel = $0 } })) { shown in
                        NavigationStack {
                            PanelView(panel: shown, player: player, client: client, bookmarks: bookmarks) { self.panel = nil }
                                .navigationTitle(shown.title)
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .confirmationAction) { Button("Done") { panel = nil } }
                                }
                                .barStays()
                        }
                        .presentationDetents([.medium, .large])
                        // Not the system's glass: it takes the player's colours.
                        .presentationBackground(Color(.systemGroupedBackground))
                        .preferredColorScheme(.dark)
                    }
                }
            }
            .onGeometryChange(for: Bool.self) { listInPlace(in: $0.size) != nil } action: { isListInPlace = $0 }
            // A pull at the top of the list would close the player, and refresh nothing.
            .interactiveDismissDisabled(isListInPlace)
            // Renaming a bookmark brings the keyboard, and the window would count as lying on its side.
            .ignoresSafeArea(.keyboard)
            .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.18), value: width)
            .animation(reduceMotion ? nil : .smooth, value: panel)
            .background { CoverFade(bookID: player.session?.libraryItemId, client: client) }
            .overlay(alignment: .topLeading) { if !hasRoomInBar { NightNotice(player: player, isInBar: false) } }
            .environment(\.colorScheme, .dark)
            // With no color picked the buttons take the window's, and that is the one for the system's look.
            .tint(accent)
            .environment(\.closePlayer) { dismiss() }
            .onChange(of: player.finished != nil) { _, isFinished in if isFinished { panel = nil } }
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
                if hasRoomInBar { ToolbarItem(placement: .principal) { NightNotice(player: player) } }
                // Beside the player an open panel reaches up to where this would lie on it.
                if player.session != nil, panel == nil || isListInPlace {
                    ToolbarItem(placement: .topBarTrailing) { RoutePicker(tint: .primary).frame(width: 36, height: 36) }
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
            // The bar would come up for a large title at times, and then it leaves out what is in its middle: the notice.
            .navigationBarTitleDisplayMode(.inline)
        }
        // Reaches the questions and menus too, which are the system's.
        .preferredColorScheme(.dark)
    }

    /// The open panel, if it takes the cover's place and is no sheet.
    private func listInPlace(in space: CGSize) -> PlayerPanel? {
        guard let panel, width == .regular, panel.fitsCoversPlace(in: space, textSize: textSize) else { return nil }
        return panel
    }

    /// Whether there is anything in this list for the book playing. Bookmarks has its button to add one, and Up
    /// Next its settings.
    private func has(_ list: PlayerPanel) -> Bool {
        switch list {
        case .chapters: return !player.chapters.isEmpty
        case .history:
            guard let history = player.history, let id = player.session?.libraryItemId else { return false }
            history.open(id)
            return !history.lines.isEmpty
        case .upNext: return app.upNext != nil && app.ahead != nil
        default: return true
        }
    }

    /// Whether the night timer's notice fits between the buttons of the bar, on the smallest phone.
    private var hasRoomInBar: Bool { textSize <= .xLarge }

    /// The cover on the left and the controls on the right, which scroll when they don't fit.
    @ViewBuilder private func sideBySide(in space: CGSize) -> some View {
        if let id = player.session?.libraryItemId {
            MovingCover(bookID: id, client: client, size: max(120, min(space.width / 2 - 64, space.height - 48)), places: fold)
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

/// The color of the book's cover, darker toward the bottom: what the player lies on. With no book it keeps
/// the last one's.
struct CoverFade: View {
    let bookID: String?
    let client: ABSClient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.downloadStore) private var store
    @Environment(\.displayScale) private var scale
    @State private var tint = CoverStore.unknownTint

    var body: some View {
        LinearGradient(colors: [tint, tint.mix(with: .black, by: 0.55)], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .task(id: bookID) {
                guard let bookID, await CoverStore.shared.image(for: bookID, pixels: Int(360 * scale), client: client, saved: store) != nil else { return }
                let found = CoverStore.shared.tint(for: bookID)
                if reduceMotion { tint = found } else { withAnimation(.easeInOut(duration: 0.6)) { tint = found } }
            }
    }
}

/// The player's cover, which grows and shrinks on its way from one of its places to another. A `CoverView`
/// keeps the size it was given, and would go there at that size.
struct MovingCover: View {
    let bookID: String
    let client: ABSClient
    let size: CGFloat
    let places: Namespace.ID

    var body: some View {
        GeometryReader { space in
            CoverView(bookID: bookID, client: client, size: size).scaleEffect(space.size.width / size, anchor: .topLeading)
        }
        .matchedGeometryEffect(id: "cover", in: places)
        .frame(width: size, height: size)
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
    /// The panel in the cover's place; the cover is small then, beside the title.
    var listInPlace: PlayerPanel?
    @State private var controlsHeight: CGFloat = 380
    private static let gap: CGFloat = 12

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: Self.gap) {
                    if let listInPlace {
                        ListInPlace(panel: listInPlace, player: player, client: client, bookmarks: bookmarks) { panel = nil }
                            .frame(height: Self.list(in: space.size, beside: controlsHeight))
                            .padding(.horizontal)
                            .frame(maxWidth: 640)
                            .transition(.opacity)
                    } else if let id = player.session?.libraryItemId {
                        MovingCover(bookID: id, client: client,
                                    size: Self.cover(in: space.size, beside: controlsHeight, largest: largestCover), places: fold)
                            .shadow(color: .black.opacity(0.45), radius: 20, y: 12)
                    }
                    PlayerControls(player: player, client: client, bookmarks: bookmarks, panel: $panel,
                                   compact: space.size.height < 640, smallCover: listInPlace == nil ? nil : fold)
                        .matchedGeometryEffect(id: "controls", in: fold)
                        .frame(maxWidth: 640)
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

    static func list(in space: CGSize, beside controls: CGFloat) -> CGFloat {
        max(240, space.height - controls - 2 * gap)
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

/// Title, the book as a thin line, the slider of the chapter, transport, and the five large buttons.
/// Rows that don't fit side by side, on a narrow screen or with large text, are laid out again to
/// fit; no word is ever broken in two.
struct PlayerControls: View {
    let player: Player
    let client: ABSClient
    let bookmarks: BookmarksModel?
    @Binding var panel: PlayerPanel?
    let compact: Bool
    /// Where the cover comes from, when it is small and beside the title.
    var smallCover: Namespace.ID?
    @State private var scrub: Scrub?
    @GestureState private var isHeld = false
    @State private var bookmarkProblem: String?
    /// The button says so for a moment after a bookmark was added.
    @State private var isBookmarked = false
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accent) private var accent
    @ScaledMetric(relativeTo: .largeTitle) private var playSize: CGFloat = 64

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
        VStack(alignment: .leading, spacing: height == .compact ? 8 : compact ? 12 : 20) {
            header
            // Above the controls, which can fill the rest of the screen.
            if let failure = player.failure { Text(failure).foregroundStyle(.red) }
            if player.isPlaceOnDeviceOnly {
                Label("Your place is saved on this device", systemImage: "wifi.slash")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            MovedNotice(player: player)
            if player.chapterSpan != nil { bookLine }
            scrubber
            transport
            PlayerStrip(player: player, panel: $panel, compact: compact)
        }
        .onChange(of: player.session?.libraryItemId) { scrub = nil }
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

    /// What is playing, with the bookmark a tap away and the rest under More.
    private var header: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 4))
        return layout {
            if let smallCover, let id = player.session?.libraryItemId {
                MovingCover(bookID: id, client: client, size: 50, places: smallCover)
                    .padding(.trailing, 8)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(player.session?.displayTitle ?? "").font(compact ? .title3.bold() : .title2.bold())
                if let id = player.session?.libraryItemId { SeriesLine(bookID: id) }
                Text(player.session?.displayAuthor ?? "").foregroundStyle(.secondary)
            }
            .playerTitle()
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                Button { Task { await addBookmark() } } label: {
                    Label {
                        Text(isBookmarked ? "Added" : "Add Bookmark")
                    } icon: {
                        // The system has no bookmark with a plus.
                        Image(systemName: isBookmarked ? "checkmark" : "bookmark")
                            .contentTransition(.symbolEffect(.replace))
                            .overlay {
                                if !isBookmarked {
                                    Image(systemName: "plus").bold().scaleEffect(0.5).padding(.bottom, 3)
                                }
                            }
                    }
                }
                .disabled(bookmarks == nil)
                .frame(minWidth: 44, minHeight: 44)
                MoreMenu(player: player, client: client, panel: $panel)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    /// How far the whole book is. It only shows: the chapter list is the way to go far.
    private var bookLine: some View {
        let place = scrub?.place ?? player.elapsed
        let done = "\(Int(place / max(player.duration, 1) * 100))%"
        let left = DurationText.length(player.timeLeft(from: place, to: player.duration)) + " left"
        return VStack(spacing: 6) {
            ProgressView(value: min(place, player.duration), total: max(player.duration, 1)).tint(.secondary)
            HStack {
                Text(done)
                Spacer()
                Text(left)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Book")
        .accessibilityValue("\(done), \(left)")
    }

    /// The slider goes over the chapter playing, or over the whole book when it has no chapters.
    /// What is left is told at the listener's speed.
    private var scrubber: some View {
        let isChapter = scrub?.isChapter ?? (player.chapterSpan != nil)
        let span = scrub?.span ?? player.chapterSpan ?? 0...max(player.duration, 1)
        let here = min(max(scrub?.place ?? player.elapsed, span.lowerBound), span.upperBound)
        return VStack(alignment: .leading, spacing: 6) {
            if isChapter, let chapter = player.chapters.index(at: span.lowerBound) {
                Text(player.chapters[chapter].title).font(.subheadline.weight(.semibold)).playerTitle()
            }
            // After a flick the slider glides on, and it doesn't always tell when that is over; at its
            // end it tells many times. So the player moves once the finger is off and the slider rests.
            // A locked bar only shows: no thumb to take hold of.
            Slider(value: Binding(get: { here }, set: {
                scrub = Scrub(span: span, isChapter: isChapter, place: $0, report: (scrub?.report ?? 0) + 1)
            }), in: span)
                .sliderThumbVisibility(player.settings.isBarLocked ? .hidden : .automatic)
                .allowsHitTesting(!player.settings.isBarLocked)
                .simultaneousGesture(DragGesture(minimumDistance: 0).updating($isHeld) { _, held, _ in held = true })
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
            HStack {
                Text(DurationText.clock(here - span.lowerBound))
                Spacer()
                if player.settings.isBarLocked { Image(systemName: "lock.fill").accessibilityLabel("Progress bar locked") }
                Spacer()
                Text("-" + DurationText.clock(player.timeLeft(from: here, to: span.upperBound)))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func letGo() {
        guard let scrub else { return }
        self.scrub = nil
        player.slide(to: scrub.place, in: scrub.isChapter ? scrub.span : nil)
    }

    private var transport: some View {
        HStack {
            Button("Previous Chapter", systemImage: "backward.end.fill") { player.previousChapter() }
                .disabled(player.chapters.isEmpty)
                .frame(minWidth: 44, minHeight: 44)
            Spacer()
            SkipButton(player: player, isForward: false)
                .font(.title)
            Spacer()
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill") {
                Task { await player.toggle() }
            }
            .font(.system(size: min(playSize, 84) * (compact ? 0.8 : 1)))
            .sensoryFeedback(.impact(weight: .medium), trigger: player.isPlaying)
            Spacer()
            SkipButton(player: player, isForward: true)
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

/// AirPlay and other outputs, in the colour of the buttons beside it: left alone it is the system's blue.
struct RoutePicker: UIViewRepresentable {
    /// Nil for the accent.
    var tint: Color?
    @Environment(\.accent) private var accent

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = UIColor(tint ?? accent)
        view.activeTintColor = UIColor(accent)
    }
}
