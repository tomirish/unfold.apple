import SwiftUI
import UnfoldKit

/// What plays after this book: the listener's picks, which can be moved and taken off, then the rest of
/// the series. Its setting is below, since it decides what is in the list.
struct UpNextPanel: View {
    let player: Player
    let upNext: UpNextModel
    let ahead: AheadDownloads
    let client: ABSClient
    /// For the rows of the page in the Library. Nil in the player, where there is no page for a book.
    var tools: LibraryTools?

    #if os(macOS)
    private static let coverMenu = "right-click", moving = "Drag a book to change the order."
    #else
    private static let coverMenu = "hold", moving = "Hold a book and drag it to change the order."
    #endif

    var body: some View {
        PanelList {
            if let problem = upNext.problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.subheadline)
                    Button("OK") { upNext.problem = nil }
                }
            }
            if !upNext.picked.isEmpty { picks }
            if !upNext.fromSeries.isEmpty { series }
            if upNext.books.isEmpty { nothing }
            // It says itself what it does.
            Section {
                if tools != nil { UpNextSettingsRows(upNext: upNext).listSides(top: 8, bottom: 8) } else { UpNextSettingsRows(upNext: upNext) }
            }
            #if os(macOS)
            // Until the Mac has a window for its settings.
            let downloads = DownloadSettingsSection(title: "Downloads", ahead: ahead)
            if tools != nil { downloads.listSides(top: 8, bottom: 8) } else { downloads }
            #endif
        }
        #if os(iOS)
        .refreshable { await upNext.refresh() }
        #endif
    }

    private var picks: some View {
        Section {
            ForEach(upNext.picked) { book in
                row(book)
                    .swipeActions {
                        Button("Take Off Up Next", systemImage: "minus.circle", role: .destructive) { Task { await upNext.remove([book.id]) } }.tint(.red)
                    }
            }
            .onMove { from, to in Task { await upNext.move(from: from, to: to) } }
        } header: {
            heading("Your Picks")
        } footer: {
            if upNext.picked.count > 1 { orderHint }
        }
    }

    @ViewBuilder private var orderHint: some View {
        let hint = Text(Self.moving).panelFooter()
        if tools != nil { hint.headingSides(bottom: 8) } else { hint }
    }

    private var series: some View {
        Section {
            ForEach(upNext.fromSeries) { book in
                row(book)
            }
        } header: {
            heading(upNext.seriesName.map { "The Rest of \($0)" } ?? "The Rest of the Series")
        }
    }

    private var nothing: some View {
        Section {
            ContentUnavailableView("Nothing Up Next", systemImage: PlayerPanel.upNext.symbol,
                                   description: Text("Add a book from its page, or \(Self.coverMenu) its cover. The rest of a series comes by itself."))
        }
    }

    @ViewBuilder private func row(_ book: UpNextBook) -> some View {
        let first = upNext.picked.first?.id, moveUp = first == book.id || !upNext.picked.contains(book) ? nil : { self.moveUp(book) }
        if let tools {
            LibraryRow(book: tools.summary(of: book), isAway: tools.library.isOffline && !tools.library.downloadedIDs.contains(book.id), moveUp: moveUp, tools: tools)
                .inLibraryList()
        } else {
            UpNextRow(book: book, client: client).bookMenu(book.id, moveUp: moveUp)
        }
    }

    /// On the page all of it begins and ends where the rows do.
    @ViewBuilder private func heading(_ title: String) -> some View {
        if tools != nil { ListHeading(title).headingSides() } else { Text(title) }
    }

    private func moveUp(_ book: UpNextBook) {
        guard let index = upNext.picked.firstIndex(of: book) else { return }
        Task { await upNext.move(from: [index], to: 0) }
    }
}

struct UpNextRow: View {
    let book: UpNextBook
    let client: ABSClient
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        RowStack {
            CoverView(bookID: book.id, client: client, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.headline)
                UpNextLine(book: book)
            }
            if !size.isAccessibilitySize { Spacer(minLength: 0) }
            DownloadMark(bookID: book.id)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Who wrote it and what is left of it, or that it can't play now. A view of its own: the places move while a book plays.
private struct UpNextLine: View {
    let book: UpNextBook
    @Environment(\.dynamicTypeSize) private var type
    @Environment(AppModel.self) private var app

    var body: some View {
        if let library = app.library {
            let isAway = library.isOffline && !library.downloadedIDs.contains(book.id)
            let left = DurationText.left(duration: book.duration, progress: library.progress[book.id], speed: library.speed(of: book.id))
            Text(isAway ? UpNextBook.needsConnection : book.line(left: left).dotted(type)).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

/// Whether a book is on this device or on its way. A view of its own, since the way there moves often.
struct DownloadMark: View {
    let bookID: String
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            switch app.downloads.state(of: bookID) {
            case .downloaded:
                Image(systemName: "arrow.down.circle.fill").accessibilityLabel("Downloaded")
            case .downloading:
                Image(systemName: app.downloads.isPaused(bookID) ? "pause.circle" : "arrow.down.circle.dotted")
                    .accessibilityLabel(app.downloads.isPaused(bookID) ? "Download paused" : "Downloading")
            case .failed:
                Image(systemName: "exclamationmark.circle").accessibilityLabel("Download failed")
            case .none:
                EmptyView()
            }
        }
        .foregroundStyle(.secondary)
    }
}

/// What decides which book plays next.
struct UpNextSettingsRows: View {
    @Bindable var upNext: UpNextModel

    var body: some View {
        Toggle(isOn: $upNext.continuesSeries) {
            Text("Continue the Series")
            Text("After your own picks. At the end of a book the next one starts by itself, unless the sleep timer is set to the end of a chapter.")
        }
        #if os(iOS)
        // Green as every switch, in the player's own color too.
        .tint(.green)
        #endif
    }
}

/// What decides which books are kept on this device.
struct DownloadSettingsSection: View {
    var title: String?
    @Bindable var ahead: AheadDownloads

    var body: some View {
        Section {
            Picker("Download Ahead", selection: $ahead.ahead) {
                ForEach(DownloadsAhead.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } header: {
            if let title { Text(title) }
        } footer: {
            let about = Text("Downloads the book you're in and the next ones after five minutes of listening. 5 GB always stay free.")
            #if os(macOS)
            about.panelFooter()
            #else
            about
            #endif
        }
        Section {
            Toggle("Use Cellular Data", isOn: $ahead.usesMobileData).disabled(ahead.ahead == .off)
            Toggle("Remove When Finished", isOn: $ahead.removesFinished)
        }
    }
}

/// Up Next on a book's page: puts it there, or takes it off again.
struct UpNextButton: View {
    let bookID: String
    let upNext: UpNextModel
    @State private var isWorking = false

    private var isPicked: Bool { upNext.picked.contains { $0.id == bookID } }

    var body: some View {
        Button {
            isWorking = true
            Task {
                if isPicked { await upNext.remove([bookID]) } else { await upNext.add([bookID]) }
                isWorking = false
            }
        } label: {
            HalfLabel(title: isPicked ? "Take Off Up Next" : "Add to Up Next", symbol: isPicked ? "minus.circle" : "text.badge.plus")
        }
        .buttonStyle(.bordered)
        .disabled(isWorking || (!isPicked && !upNext.canAdd(bookID)))
        .sensoryFeedback(.success, trigger: isPicked) { _, now in now }
    }
}

extension View {
    /// The menu of a book anywhere it is shown: hold its row or its cover.
    func bookMenu(_ bookID: String, isPlayable: Bool = true, isPDF: Bool = false, moveUp: (() -> Void)? = nil) -> some View {
        modifier(BookMenu(bookID: bookID, isPlayable: isPlayable, isPDF: isPDF, moveUp: moveUp))
    }
}

private struct BookMenu: ViewModifier {
    let bookID: String
    let isPlayable: Bool
    /// Nothing to hear, now or next.
    let isPDF: Bool
    /// Before the other picks of Up Next, in its own list.
    let moveUp: (() -> Void)?
    @Environment(AppModel.self) private var app
    @State private var asksToFinish = false
    @State private var asksToRemove = false

    func body(content: Content) -> some View {
        content.contextMenu {
            if !isPDF { Button("Play Now", systemImage: "play") { Task { await app.play(bookID) } }.disabled(!isPlayable) }
            if let moveUp { Button("Move to the Top", systemImage: "arrow.up.to.line", action: moveUp) }
            if !isPDF, let upNext = app.upNext {
                if upNext.picked.contains(where: { $0.id == bookID }) {
                    Button("Take Off Up Next", systemImage: "minus.circle") { Task { await upNext.remove([bookID]) } }
                } else {
                    Button("Add to Up Next", systemImage: "text.badge.plus") { Task { await upNext.add([bookID]) } }
                        .disabled(!isPlayable || !upNext.canAdd(bookID))
                }
            }
            DownloadMenuButton(bookID: bookID, asksToRemove: $asksToRemove, problem: Bindable(app).problem)
            FinishButton(bookID: bookID, asksToFinish: $asksToFinish)
        }
        .finishQuestion(isPresented: $asksToFinish) { await app.finish?.markFinished() }
        .removeQuestion(of: bookID, isPresented: $asksToRemove, isPDF: isPDF)
    }
}

extension AppModel {
    /// Plays a book. From a list, the books after it there come next.
    func play(_ bookID: String, from list: [String]? = nil) async {
        await player?.play(bookID)
        if let list, player?.session?.libraryItemId == bookID { await upNext?.goOn(through: list, after: bookID) }
    }
}
