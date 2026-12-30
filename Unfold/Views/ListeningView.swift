import SwiftUI
import UnfoldKit

/// The books in progress, one card on the screen and the others a swipe away, with the next book of its series
/// under it. With nothing in progress, books to begin. On a narrow page this is above the books, on a wide one
/// it is in the right half.
struct CurrentBooks: View {
    let tools: LibraryTools
    @Bindable var navigation: Navigation
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The next book of each one's series.
    @State private var next: [String: BookSummary] = [:]

    /// The latest heard first. That is the one in the player, before anything of it was heard too.
    private var ids: [String] {
        let begun = tools.library.continueListening.map(\.id)
        guard let loaded = tools.player.session?.libraryItemId else { return begun }
        return [loaded] + begun.filter { $0 != loaded }
    }

    /// Scrolled away, or behind a page or another tab, the card of a playing book needs no new time each second.
    private var isSeen: Bool { navigation.tab == .library && navigation.areCardsInView && navigation.libraryPath.isEmpty }

    var body: some View {
        let _ = Redraws.count("CurrentBooks")
        let ids = ids, cards = navigation.deck.ids
        // Not a Group: with nothing in it, it would never appear, and the cards with it.
        VStack(spacing: 0) {
            if !cards.isEmpty {
                VStack(spacing: 12) {
                    strip(cards).onGeometryChange(for: InView.self) { InView(bottom: $0.frame(in: .scrollView(axis: .vertical)).maxY) } action: {
                        if $0 != .edge { navigation.areCardsInView = $0 == .shown }
                    }
                    if cards.count > 1 {
                        PageDots(count: cards.count, page: Binding(get: { cards.firstIndex(of: navigation.deck.chosen ?? "") ?? 0 },
                                                                    set: { page in withAnimation(reduceMotion ? nil : .smooth) { navigation.deck.show(cards[page]) } }))
                    }
                    nextRow(cards)
                }
            } else if let books = app.discover?.books, !books.isEmpty {
                DiscoverRow(books: Array(books.prefix(12)), tools: tools)
            }
        }
        // Back from another page, tab or app: a book started there is the one to see.
        .onAppear { navigation.deck.open(ids) }
        .onChange(of: phase) { if phase == .active { navigation.deck.open(ids) } }
        .onChange(of: ids) { navigation.deck.follow(ids) }
        // Not in the body: the places move while a book plays, and `turns` tells what matters here.
        .onChange(of: Source(ids: ids, turns: tools.library.turns, rounds: tools.browse.rounds, loaded: tools.player.session?.id), initial: true) {
            next = Dictionary(uniqueKeysWithValues: ids.compactMap { id in
                tools.browse.next(after: id, isAgain: app.upNext?.isHeardAgain(id) == true).map { (id, $0) }
            })
        }
    }

    private struct Source: Equatable {
        let ids: [String]
        let turns: Int
        let rounds: Int
        let loaded: String?
    }

    /// Between the two it stays as it was, so that a finger resting there makes nothing come and go.
    private enum InView {
        case shown, edge, gone
        init(bottom: CGFloat) { self = bottom <= 0 ? .gone : bottom < 30 ? .edge : .shown }
    }

    private func strip(_ cards: [String]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(Array(cards.enumerated()), id: \.element.asCard) { place, id in
                    CurrentCard(id: id, place: cards.count > 1 ? "\(place + 1) of \(cards.count)" : nil, isSeen: isSeen, tools: tools, navigation: navigation)
                        .padding(.horizontal)
                        // Room for the cover's shadow.
                        .padding(.vertical, 8)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: Binding(get: { navigation.deck.chosen?.asCard }, set: { if let card = $0 { navigation.deck.show(card.book) } }))
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        .scrollIndicators(.hidden)
        .scrollDisabled(cards.count < 2)
        // It would go on into the margin where the system puts the tabs at the side.
        .clipped()
        .padding(.vertical, -8)
    }

    /// While any card has a next book the row keeps its room, so that nothing below jumps from card to card.
    @ViewBuilder private func nextRow(_ cards: [String]) -> some View {
        let mine = navigation.deck.chosen.flatMap { next[$0] }
        if let book = mine ?? cards.lazy.compactMap({ next[$0] }).first {
            NextRow(book: book, tools: tools)
                .opacity(mine == nil ? 0 : 1)
                .disabled(mine == nil)
                .accessibilityHidden(mine == nil)
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: mine)
                .padding(.horizontal)
        }
    }
}

/// Not the book's id alone: the page goes back to the row it was left at by that id, and would take the cards along.
private struct CardID: Hashable {
    let book: String
}

private extension String {
    var asCard: CardID { CardID(book: self) }
}

/// The system's dots. Of many books it draws as many as fit, and VoiceOver goes from one to the other with them.
private struct PageDots: UIViewRepresentable {
    let count: Int
    @Binding var page: Int

    func makeCoordinator() -> Hand { Hand() }

    func makeUIView(context: Context) -> UIPageControl {
        let dots = UIPageControl()
        dots.pageIndicatorTintColor = .tertiaryLabel
        dots.currentPageIndicatorTintColor = .label
        dots.backgroundStyle = .minimal
        dots.addTarget(context.coordinator, action: #selector(Hand.moved), for: .valueChanged)
        return dots
    }

    func updateUIView(_ dots: UIPageControl, context: Context) {
        context.coordinator.move = { page = $0 }
        if dots.numberOfPages != count { dots.numberOfPages = count }
        if dots.currentPage != page { dots.currentPage = page }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView dots: UIPageControl, context: Context) -> CGSize? {
        CGSize(width: min(dots.size(forNumberOfPages: count).width, proposal.width ?? .infinity), height: 24)
    }

    @MainActor final class Hand: NSObject {
        var move: ((Int) -> Void)?
        @objc func moved(_ dots: UIPageControl) { move?(dots.currentPage) }
    }
}

/// A book in progress. The cover and the words open its page; the wide button plays it, and the page stays.
private struct CurrentCard: View {
    let id: String
    /// "2 of 3", for VoiceOver.
    let place: String?
    let isSeen: Bool
    let tools: LibraryTools
    let navigation: Navigation
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .title3) private var scaled: CGFloat = 146
    private var cover: CGFloat { min(scaled, 190) }

    private var title: String {
        tools.library.continueListening.first { $0.id == id }?.title ?? tools.player.session?.displayTitle ?? ""
    }

    /// The series and the number in it, or who wrote it.
    private var line: String {
        if let entry = tools.browse.series(of: id).first, let name = entry.series { return entry.number.map { "\(name), Book \($0)" } ?? name }
        return tools.library.continueListening.first { $0.id == id }?.author ?? tools.player.session?.displayAuthor ?? ""
    }

    var body: some View {
        let isLarge = type.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        layout {
            Button { tools.open(.book(id)) } label: {
                CoverView(bookID: id, client: tools.client, size: cover)
                    .overlay(alignment: .bottom) {
                        CardTime(id: id, isSeen: isSeen, tools: tools) { book in
                            if let heard = book?.heard, heard > 0 {
                                HeardBar(part: heard).padding(5).background(.regularMaterial, in: .capsule).padding(6)
                            }
                        }
                    }
                    .shadow(radius: 6, y: 3)
            }
            .buttonStyle(.plain)
            .bookMenu(id)
            // The words beside it are the same button.
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Button { tools.open(.book(id)) } label: {
                    ZStack(alignment: .topLeading) {
                        // As high on every card: the page below must not move from one to the next.
                        if place != nil {
                            words(Text(verbatim: isLarge ? " \n \n " : " \n "), Text(verbatim: isLarge ? " \n " : " ")) { Text(verbatim: isLarge ? " \n " : " ") }.hidden()
                        }
                        words(Text(title), Text(line)) {
                            // What is left of it, or why Play did nothing.
                            CardTime(id: id, isSeen: isSeen, tools: tools) { Text(tools.player.failure(of: id).map(WidgetBook.short) ?? $0?.left ?? "") }
                        }
                    }
                    .contentShape(.rect)
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .accessibilityValue(place ?? "")
                .accessibilityHint("Shows the book")
                if !isLarge { Spacer(minLength: 0) }
                ResumeButton(id: id, player: tools.player, navigation: navigation)
            }
            .frame(minHeight: isLarge ? nil : cover)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func words(_ title: Text, _ line: Text, @ViewBuilder left: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            title.font(.title3.bold()).lineLimit(type.isAccessibilitySize ? 3 : 2)
            line.font(.subheadline).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? 2 : 1)
            left().font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(type.isAccessibilitySize ? 2 : 1)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The small parts of a card that follow the place. Views of their own, so that the page doesn't. A card that is not
/// seen keeps what it had last.
private struct CardTime<Content: View>: View {
    let id: String
    let isSeen: Bool
    let tools: LibraryTools
    @ViewBuilder let content: (CurrentBook?) -> Content
    @State private var last = Last()

    private final class Last { var book: CurrentBook? }

    var body: some View {
        let _ = Redraws.count("CardTime")
        if isSeen || last.book == nil { let _ = last.book = CurrentBook(id: id, player: tools.player, library: tools.library) }
        content(last.book)
    }
}

private struct ResumeButton: View {
    let id: String
    let player: Player
    let navigation: Navigation
    @State private var isOpening = false

    private var plays: Bool { player.isPlaying && player.session?.libraryItemId == id }

    var body: some View {
        Button {
            isOpening = true
            Task {
                await navigation.resume(id, with: player)
                isOpening = false
            }
        } label: {
            Label(plays ? "Pause" : "Resume", systemImage: plays ? "pause.fill" : "play.fill")
                .fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7).onAccent().frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .disabled(isOpening)
    }
}

/// The next book of the series of the card above. A tap shows it, its button plays it.
private struct NextRow: View {
    let book: BookSummary
    let tools: LibraryTools
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(spacing: 8) {
            Button { tools.open(.book(book.id)) } label: {
                HStack(spacing: 12) {
                    if !type.isAccessibilitySize { CoverView(bookID: book.id, client: tools.client, size: 48) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Next in the series").font(.footnote).foregroundStyle(.secondary)
                        // Each as high as the others.
                        Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(type.isAccessibilitySize ? 2 : 1, reservesSpace: true)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the book")
            .bookMenu(book.id)
            PlayBookButton(book: book, player: tools.player)
        }
        .padding(.vertical, 8)
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
    }
}

/// Books to begin. The title opens all of them.
private struct DiscoverRow: View {
    let books: [BookSummary]
    let tools: LibraryTools
    @ScaledMetric(relativeTo: .body) private var scaled: CGFloat = 150
    private var cover: CGFloat { min(scaled, 280) }
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            MoreTitle("Discover") { tools.open(.discover) }.padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(books, id: \.id.asCard) { book in
                        Button { tools.open(.book(book.id)) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                CoverView(bookID: book.id, client: tools.client, size: cover).shadow(radius: 6, y: 3).padding(.bottom, 4)
                                Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(type.isAccessibilitySize ? 4 : 2)
                                Text(book.author).font(.footnote).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? 3 : 1)
                            }
                            .multilineTextAlignment(.leading)
                            .frame(width: cover, alignment: .leading)
                            .contentShape(.rect)
                            .accessibilityElement(children: .combine)
                        }
                        .buttonStyle(.plain)
                        .bookMenu(book.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 8)
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .clipped()
        }
    }
}

/// A title that opens everything there is of what stands under it.
struct MoreTitle: View {
    let title: String
    let open: () -> Void

    init(_ title: String, open: @escaping () -> Void) {
        self.title = title
        self.open = open
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Text(title).font(.title2.bold()).multilineTextAlignment(.leading)
                Image(systemName: "chevron.forward").font(.headline).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the whole list")
        .accessibilityAddTraits(.isHeader)
    }
}

/// All of Discover, as a list.
struct DiscoverPage: View {
    let tools: LibraryTools
    @Environment(AppModel.self) private var app

    var body: some View {
        let books = app.discover?.books ?? []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(books) { book in
                    LibraryRow(book: book, tools: tools)
                    Divider()
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .overlay { if books.isEmpty { ContentUnavailableView("No Books Here Now", systemImage: "binoculars") } }
        .navigationTitle("Discover")
        .inlineTitle()
    }
}

/// The right half of a wide page while nothing is opened there: the books in progress, and what plays after them.
/// With the list put away it has the whole width, and the two stand on both sides of an open Duo's fold.
struct ListeningPage: View {
    let tools: LibraryTools
    let navigation: Navigation
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    @State private var place = BookPlace()
    private var isSideBySide: Bool { place.width >= 700 && !type.isAccessibilitySize }

    var body: some View {
        ScrollView {
            let layout = isSideBySide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
            layout {
                CurrentBooks(tools: tools, navigation: navigation).frame(width: isSideBySide ? place.crease : nil)
                upNext
            }
            .padding(.vertical)
            // Never wider than the page offers, as its width is measured here.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGRect.self) { CGRect(x: $0.frame(in: .global).minX, y: 0, width: $0.size.width, height: 0) } action: { place = BookPlace($0) }
        }
        .refreshable { await tools.library.load() }
        .overlay {
            if navigation.deck.ids.isEmpty, app.discover?.books.isEmpty != false, app.upNext?.books.isEmpty != false {
                ContentUnavailableView {
                    Label("Choose a Book", systemImage: "book")
                } actions: {
                    // The books, and what keeps them from loading, are all in the list.
                    if navigation.isListHidden { Button("Show List") { navigation.isListHidden = false } }
                }
            }
        }
    }

    @ViewBuilder private var upNext: some View {
        if let books = app.upNext?.books, !books.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                MoreTitle(PlayerPanel.upNext.title) { tools.open(.upNext) }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(books.prefix(12)) { book in
                        LibraryRow(book: book.summary, tools: tools)
                    }
                }
            }
            .padding(.horizontal)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
