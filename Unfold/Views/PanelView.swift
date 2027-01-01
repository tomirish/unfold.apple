import SwiftUI
import UnfoldKit

/// The right pane beside the player (or a sheet, folded).
struct PanelView: View {
    let panel: PlayerPanel
    let player: Player
    let client: ABSClient
    let bookmarks: BookmarksModel?
    let close: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        switch panel {
        case .details:
            if let id = player.session?.libraryItemId { DetailsPanel(bookID: id, client: client).id(id) }
        case .chapters:
            ChaptersPanel(player: player)
        case .bookmarks:
            if let bookmarks { BookmarksPanel(player: player, bookmarks: bookmarks) }
        case .history:
            if let history = player.history { HistoryPanel(player: player, history: history) }
        case .sleep:
            SleepPanel(player: player, close: close)
        case .upNext:
            if let upNext = app.upNext, let ahead = app.ahead {
                UpNextPanel(player: player, upNext: upNext, ahead: ahead, client: client)
            }
        }
    }
}

extension EnvironmentValues {
    /// The list lies on the player's own colours, so its rows have none.
    @Entry var isInCoversPlace = false
}

/// The list of a panel.
struct PanelList<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.isInCoversPlace) private var isInCoversPlace

    var body: some View {
        List { Group { content }.listRowBackground(isInCoversPlace ? Color.clear : nil) }
    }
}

extension View {
    /// Small and gray, as the system draws it in a sheet. In the cover's place it would look like one more row.
    func panelFooter() -> some View { font(.footnote).foregroundStyle(.secondary).listRowSeparator(.hidden) }
}

/// A panel in the place of the player's cover, on the player's own colours.
struct ListInPlace: View {
    let panel: PlayerPanel
    let player: Player
    let client: ABSClient
    let bookmarks: BookmarksModel?
    let close: () -> Void
    @AccessibilityFocusState private var isTitleFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(panel.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isTitleFocused)
                    // Before the button, which is higher.
                    .accessibilitySortPriority(1)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.footnote.bold())
                        .frame(width: 30, height: 30)
                        .background(.primary.opacity(0.16), in: .circle)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close \(panel.title)")
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .padding(.vertical, 2)
            Divider()
            PanelView(panel: panel, player: player, client: client, bookmarks: bookmarks, close: close)
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .environment(\.defaultMinListHeaderHeight, 0)
                // The player around it bounces only when it does not fit, and then this could not be pulled to refresh.
                .scrollBounceBehavior(.always)
                .environment(\.isInCoversPlace, true)
                .id(panel)
        }
        .background(LinearGradient(colors: [.primary.opacity(0.13), .primary.opacity(0.08)], startPoint: .leading, endPoint: .trailing))
        .clipShape(.rect(cornerRadius: 22))
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, close)
        .onChange(of: panel, initial: true) { isTitleFocused = true }
    }
}

struct DetailsPanel: View {
    let bookID: String
    let client: ABSClient
    @State private var page = BookPage()

    var body: some View {
        List {
            if let book = page.book {
                Section {
                    LabeledContent("Author", value: book.author)
                    if !book.narrator.isEmpty { LabeledContent("Narrator", value: book.narrator) }
                    LabeledContent("Length", value: DurationText.length(book.duration))
                    LabeledContent("Chapters", value: "\(book.chapters.count)")
                }
                if !book.summary.isEmpty {
                    Section("About This Book") { Text(book.summary) }
                }
            } else if page.failure == nil {
                ProgressView()
            }
        }
        .overlay {
            if page.book == nil, let failure = page.failure {
                CantLoad(title: "Can't Load Book Details", error: failure) { await load() }
            }
        }
        .task { await load() }
    }

    private func load() async { await page.load(bookID, from: client, library: nil) }
}

/// A title with a time at the end of the line, or below it at the largest text sizes. The time is
/// never broken over two lines.
struct TimedRow<Title: View>: View {
    let seconds: Double
    @ViewBuilder let title: Title
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            title.frame(maxWidth: .infinity, alignment: .leading)
            Text(DurationText.clock(seconds)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
        .contentShape(Rectangle())
    }
}

struct ChaptersPanel: View {
    let player: Player
    @Environment(\.accent) private var accent

    var body: some View {
        ScrollViewReader { proxy in
            PanelList {
                ForEach(Array(player.chapters.enumerated()), id: \.element.id) { index, chapter in
                    Button {
                        player.seek(to: chapter.start)
                    } label: {
                        HStack {
                            if index == player.chapterIndex {
                                Image(systemName: "speaker.wave.2.fill").foregroundStyle(accent).accessibilityLabel("Playing")
                            }
                            TimedRow(seconds: chapter.duration) {
                                Text(chapter.title)
                                    .fontWeight(index == player.chapterIndex ? .semibold : .regular)
                                    .foregroundStyle(index < (player.chapterIndex ?? 0) ? .secondary : .primary)
                            }
                        }
                        .lineOfList()
                    }
                    .rowButton()
                    .tint(.primary)
                    .id(chapter.id)
                }
            }
            .overlay {
                if player.chapters.isEmpty { ContentUnavailableView("No Chapters", systemImage: "list.bullet") }
            }
            .onAppear { show(player.chapterIndex, in: proxy) }
            // Again a moment later: in a sheet that is just coming up the list doesn't move yet.
            .task {
                try? await Task.sleep(for: .milliseconds(100))
                show(player.chapterIndex, in: proxy)
            }
        }
    }

    private func show(_ index: Int?, in list: ScrollViewProxy) {
        if let index { list.scrollTo(player.chapters[index].id, anchor: .center) }
    }
}

struct BookmarksPanel: View {
    let player: Player
    let bookmarks: BookmarksModel
    @State private var renaming: Bookmark?
    @State private var newTitle = ""

    var body: some View {
        PanelList {
            Section {
                Button("Add a Bookmark Here", systemImage: "bookmark.fill") {
                    Task {
                        await bookmarks.add(at: player.elapsed,
                                            title: BookmarksModel.defaultTitle(at: player.elapsed, chapters: player.chapters))
                    }
                }
            } footer: {
                if let error = bookmarks.error { Text(error.message).foregroundStyle(.red) }
            }
            Section {
                ForEach(bookmarks.bookmarks) { mark in
                    Button {
                        player.seek(to: mark.time)
                    } label: {
                        TimedRow(seconds: mark.time) { Text(mark.title) }.lineOfList()
                    }
                    .rowButton()
                    .tint(.primary)
                    .swipeActions {
                        // The accent goes for a button that deletes too, unless it has a color of its own.
                        Button("Delete", role: .destructive) { Task { await bookmarks.delete(mark) } }.tint(.red)
                        Button("Rename") {
                            newTitle = mark.title
                            renaming = mark
                        }
                    }
                }
            }
        }
        .overlay {
            if bookmarks.bookmarks.isEmpty {
                ContentUnavailableView("No Bookmarks Yet", systemImage: "bookmark")
            }
        }
        .alert("Rename Bookmark", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let mark = renaming { Task { await bookmarks.rename(mark, to: newTitle) } }
                renaming = nil
            }
        }
    }
}
