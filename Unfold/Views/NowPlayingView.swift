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
    /// Whether the system puts the bar's buttons at a side edge, as on a Duo. Not known before the first layout.
    @State private var isBarAtSide: Bool?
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
                                               description: app.failure(on: nil).map { Text($0) })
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
                                         largestCover: 800, fold: fold, listInPlace: listInPlace, isMoreInBar: isMoreInBar)
                        }
                    }
                    // Over the tabs the player is drawn once without a size before it gets its shape: a list
                    // put up as a sheet then would stay, over the one in its place.
                    .onChange(of: space.size != .zero, initial: true) { _, isLaidOut in if isLaidOut { isOpening = false } }
                    .sheet(item: Binding(get: { listInPlace == nil && space.size != .zero ? panel : nil }, set: { if !isListInPlace { panel = $0 } })) { shown in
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
            .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing > 0 } action: { isBarAtSide = $0 }
            // A pull at the top of the list would close the player, and refresh nothing.
            .interactiveDismissDisabled(isListInPlace)
            // Renaming a bookmark brings the keyboard, and the window would count as lying on its side.
            .ignoresSafeArea(.keyboard)
            .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.18), value: width)
            .animation(reduceMotion ? nil : .smooth, value: panel)
            .background { CoverFade(bookID: player.session?.libraryItemId, client: client) }
            .overlay(alignment: .topLeading) { if isBarAtSide != nil, !hasRoomInBar { NightNotice(player: player, isInBar: false) } }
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
                if player.session != nil, isMoreInBar {
                    ToolbarItem(placement: .topBarTrailing) {
                        MoreMenu(player: player, client: client, bookmarks: bookmarks, panel: $panel, isInBar: true)
                            .environment(\.closePlayer) { dismiss() }
                    }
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

    private var isUprightPhone: Bool { width == .compact && height == .regular }

    /// On an ordinary phone. A folded Duo has only Close at the side: anything else in its bar would take a row
    /// above the cover.
    private var isMoreInBar: Bool { isUprightPhone && isBarAtSide == false }

    /// Whether the night timer's notice fits between the buttons of the bar, on the smallest phone.
    private var hasRoomInBar: Bool {
        guard let isBarAtSide else { return false }
        return textSize <= .xLarge && !(isUprightPhone && isBarAtSide)
    }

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
    var isMoreInBar = false
    @State private var controlsHeight: CGFloat = 340
    private static let gap: CGFloat = 4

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
                                   compact: space.size.height < 680, smallCover: listInPlace == nil ? nil : fold, isMoreInBar: isMoreInBar)
                        // The system leaves a margin of its own at the bottom of most screens.
                        .padding(.bottom, space.safeAreaInsets.bottom > 0 ? -12 : 0)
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
        max(96, min(largest, space.width - 32, space.height - controls - 2 * gap))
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
    @Environment(AppModel.self) private var app
    @State private var isOpening = false

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: 14) {
                    CoverView(bookID: book.libraryItemId, client: client, size: max(96, min(320, space.size.width - 48, space.size.height - 260)))
                        .shadow(color: .black.opacity(0.45), radius: 20, y: 12)
                    Text(book.displayTitle ?? "").font(.title2.bold()).playerTitle()
                    Label("Finished", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    if let failure = app.failure(on: book.libraryItemId) { Text(failure).foregroundStyle(.red) }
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

/// Title, the slider of the chapter with how far the book is, transport, and the strip of buttons.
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
    var isMoreInBar = false
    @State private var scrub: Scrub?
    @GestureState private var isHeld = false
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var textSize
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
        VStack(alignment: .leading, spacing: height == .compact ? 8 : compact || width == .compact ? 12 : 20) {
            header
            // Above the controls, which can fill the rest of the screen.
            if let failure = player.session.flatMap({ player.failure(of: $0.libraryItemId) }) ?? app.playProblem {
                Text(failure).foregroundStyle(.red)
            }
            if player.isPlaceOnDeviceOnly {
                Label("Your place is saved on this device", systemImage: "wifi.slash")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            MovedNotice(player: player)
            scrubber
            transport
            PlayerStrip(player: player, panel: $panel)
        }
        .onChange(of: player.session?.libraryItemId) { scrub = nil }
        .padding()
        // At its full height, or the times shrink to fit a screen that scrolls anyway.
        .fixedSize(horizontal: false, vertical: true)
        .sensoryFeedback(.success, trigger: bookmarks?.bookmarks.count ?? 0) { old, new in new > old }
    }

    /// What is playing, with More beside it where the bar has no place for that.
    private var header: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 4))
        return layout {
            if let smallCover, let id = player.session?.libraryItemId {
                MovingCover(bookID: id, client: client, size: 44, places: smallCover)
                    .padding(.trailing, 8)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(player.session?.displayTitle ?? "")
                    .font(compact ? .title3.bold() : .title2.bold())
                    .lineLimit(textSize.isAccessibilitySize ? nil : isShortPhone ? 1 : 2)
                if let id = player.session?.libraryItemId {
                    // The number stays when the name is too long.
                    SeriesLine(bookID: id).lineLimit(isShortPhone && !textSize.isAccessibilitySize ? 1 : nil).truncationMode(.middle)
                }
            }
            .playerTitle()
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isMoreInBar {
                MoreMenu(player: player, client: client, bookmarks: bookmarks, panel: $panel)
                    .frame(minWidth: 44, minHeight: 44)
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
    }

    /// A folded Duo and the smallest iPhones, where each line comes off the cover.
    private var isShortPhone: Bool { compact && width == .compact && height == .regular }

    /// The slider goes over the chapter playing, or over the whole book when it has no chapters.
    /// What is left is told at the listener's speed.
    private var scrubber: some View {
        let isChapter = scrub?.isChapter ?? (player.chapterSpan != nil)
        let span = scrub?.span ?? player.chapterSpan ?? 0...max(player.duration, 1)
        let here = min(max(scrub?.place ?? player.elapsed, span.lowerBound), span.upperBound)
        let chapter = isChapter ? player.chapters.index(at: span.lowerBound).map { player.chapters[$0].title } : nil
        return VStack(alignment: .leading, spacing: 6) {
            if !compact, let chapter { chapterLine(chapter) }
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
            times(from: DurationText.clock(here - span.lowerBound), to: "-" + DurationText.clock(player.timeLeft(from: here, to: span.upperBound)),
                  chapter: compact ? chapter : nil, hasBook: compact || chapter == nil)
        }
    }

    /// The chapter, and how far the whole book is: beside it, or below where the chapter's name is long.
    private func chapterLine(_ chapter: String) -> some View {
        let name = Text(chapter).font(.subheadline.weight(.semibold))
        let book = Text("\(bookDone) · \(bookLeft)")
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityLabel("Book")
            .accessibilityValue("\(bookDone), \(bookLeft)")
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                name
                Spacer()
                book
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: 4) {
                name
                book
            }
        }
        .playerTitle()
    }

    /// Under the slider. In a low window how far the book is stands between the times, or below them when that
    /// is too long; so it does for a book without chapters.
    private func times(from start: String, to end: String, chapter: String?, hasBook: Bool) -> some View {
        let lock = Image(systemName: "lock.fill").accessibilityLabel("Progress bar locked")
        let book = Text([chapter, "\(bookDone) of book"].compactMap(\.self).joined(separator: " · "))
            .accessibilityLabel([chapter, "Book"].compactMap(\.self).joined(separator: ", "))
            .accessibilityValue("\(bookDone), \(bookLeft)")
        return ViewThatFits(in: .horizontal) {
            HStack {
                Text(start)
                Spacer(minLength: 0)
                if player.settings.isBarLocked { lock }
                if hasBook { book }
                Spacer(minLength: 0)
                Text(end)
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(start)
                    Spacer()
                    if player.settings.isBarLocked { lock }
                    Spacer()
                    Text(end)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                if hasBook { book.playerTitle() }
            }
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private var bookDone: String { "\(Int((scrub?.place ?? player.elapsed) / max(player.duration, 1) * 100))%" }
    private var bookLeft: String { DurationText.length(player.timeLeft(from: scrub?.place ?? player.elapsed, to: player.duration)) + " left" }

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

    private func spoken(_ seconds: Double, of total: Double) -> String {
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .wide)
        return "\(Duration.seconds(seconds).formatted(style)) of \(Duration.seconds(total).formatted(style))"
    }
}
