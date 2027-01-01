import CarPlay
import UnfoldKit

/// Unfold in the car (and on HomeView): the book the listener is in with Up Next below it, what is new, the library,
/// and the system Now Playing screen. Everything comes from the same models the phone uses.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPTabBarTemplateDelegate, CPInterfaceControllerDelegate {
    private var interface: CPInterfaceController?
    /// What each tab holds now.
    private var shown: [ObjectIdentifier: Shown] = [:]
    private var isFollowing = false
    private var wasOffline = false
    /// The places kept on the phone, for a library that could not load.
    private var placesHere: [String: MediaProgress] = [:]
    var app = AppModel.shared
    /// The phone's choice of lists.
    var defaults = UserDefaults.standard
    /// Opens a list over the tabs. Now Playing on top of the deepest, a series' books, is the fourth of the five
    /// templates CarPlay lets an audio app stack.
    lazy var open: (CPListTemplate) -> Void = { [weak self] in self?.interface?.pushTemplate($0, animated: true, completion: Self.done) }
    /// Back to the tabs from a list. The player and a message stay where they are: the list under them closes once it is there again.
    lazy var closeLists: () -> Void = { [weak self] in
        guard let interface = self?.interface, interface.presentedTemplate == nil, interface.topTemplate is CPListTemplate else { return }
        interface.popToRootTemplate(animated: true, completion: Self.done)
    }
    /// Without a completion the car ends Unfold over a template it can't show or take away now, such as a second message.
    private static let done: (Bool, (any Error)?) -> Void = { _, _ in }
    let continueTab = CPListTemplate(title: "Continue", sections: [])
    let newTab = CPListTemplate(title: "New", sections: [])
    let libraryTab = CPListTemplate(title: "Library", sections: [])

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        interface = interfaceController
        interfaceController.delegate = self
        app.carSigns.insert(.screen)
        continueTab.tabImage = UIImage(systemName: "play.circle")
        newTab.tabImage = UIImage(systemName: BookLayouts.Screen.new.symbol)
        libraryTab.tabImage = UIImage(systemName: "books.vertical")
        let tabs = CPTabBarTemplate(templates: tabs(most: CPTabBarTemplate.maximumTabCount))
        tabs.delegate = self
        interfaceController.setRootTemplate(tabs, animated: false, completion: Self.done)
        setUpNowPlaying()
        Task { await fillLists() }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        interface = nil
        app.carSigns.remove(.screen)
    }

    func templateDidAppear(_ template: CPTemplate, animated: Bool) { closeOldLists() }

    private func closeOldLists() {
        if app.library?.isOffline == true { closeLists() }
    }

    func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
        Task { await reload() }
    }

    /// One tab more than the car takes ends Unfold there and then. New goes first: its books are in the library too.
    func tabs(most: Int) -> [CPListTemplate] {
        Array((most >= 3 ? [continueTab, newTab, libraryTab] : [continueTab, libraryTab]).prefix(most))
    }

    // MARK: Lists

    /// The car can open Unfold with no window, so it starts the account itself.
    func fillLists() async {
        await app.start()
        followSignIn()
        if !isFollowing { follow() }
        await reload()
    }

    /// The tabs change with every book that ends or is added on the phone, and with the time heard.
    private func follow() {
        isFollowing = true
        withObservationTracking { show() } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    /// Loads the library again each time someone signs in.
    private func followSignIn() {
        withObservationTracking { _ = app.library } onChange: { [weak self] in
            Task { @MainActor in
                self?.followSignIn()
                await self?.reload()
            }
        }
    }

    private func reload() async {
        // What is on the phone needs no server, so it never waits for one.
        show()
        guard let library = app.library else { return }
        await library.load(ifOlderThan: Self.oldAfter)
        guard library === app.library else { return }
        placesHere = library.couldNotLoad ? app.downloadStore.places() : [:]
        show()
    }

    private static let oldAfter: TimeInterval = 300

    private func show() {
        guard let library = app.library, let browse = app.browse, let upNext = app.upNext else {
            for tab in [continueTab, newTab, libraryTab] { fill(tab, .rows([]), empty: [app.isLocked ? "Unlock Your iPhone" : "Sign In on iPhone"]) }
            return
        }
        let isOffline = library.isOffline, facts = facts(library), most = CPListTemplate.maximumItemCount
        // A list opened before has all the books, and most of them don't play now. The tabs have those that do.
        if isOffline, !wasOffline { closeLists() }
        wasOffline = isOffline
        let empty = !isOffline ? ["No Books", "Nothing here yet."]
            : [library.error == .offline ? "No Connection" : "Can't Load Books", "Only downloaded books play now."]
        fill(continueTab, .rows(CarListing.continuing(current(library, upNext, facts), upNext: upNext.books, facts, limit: most)), empty: empty)
        fill(newTab, .rows(CarListing.newest(browse.newest, facts, limit: most)), empty: empty)
        if isOffline {
            fill(libraryTab, .rows(CarListing.downloads(app.downloads.downloaded, facts, limit: most)), empty: empty)
        } else {
            let color = UIColor(app.appearance.shades.color).resolvedColor(with: interface?.carTraitCollection ?? .current)
            fill(libraryTab, library.books.isEmpty ? .rows([]) : .tiles(CarListing.tiles(ListLayout(from: defaults)), color), empty: empty)
        }
    }


    private func facts(_ library: LibraryModel) -> CarFacts {
        CarFacts(progress: library.progress.merging(placesHere) { told, _ in told }, speed: library.speed,
                 here: Set(app.downloads.downloaded.map(\.id) + [app.player?.session?.libraryItemId].compactMap(\.self)), isOffline: library.isOffline)
    }

    /// The book in the player, or the one Up Next follows, so that what stands below it is what plays after it. Once that one
    /// is finished, what is up next is what to go on with; with nothing there it is the first in Continue Listening.
    private func current(_ library: LibraryModel, _ upNext: UpNextModel, _ facts: CarFacts) -> BookSummary? {
        if let session = app.player?.session {
            return BookSummary(id: session.libraryItemId, title: session.displayTitle ?? "", author: session.displayAuthor ?? "", duration: session.duration)
        }
        guard let id = upNext.current else { return library.continueListening.first }
        if let book = library.continueListening.first(where: { $0.id == id }) { return book }
        // With no library it is known from its series.
        if library.couldNotLoad, let book = upNext.currentBook, facts.isInProgress(id) { return book.summary }
        return upNext.books.isEmpty ? library.continueListening.first : nil
    }

    private enum Content: Equatable {
        case rows([CarSection]), tiles([BookLayouts.Screen], UIColor)
    }

    private struct Shown: Equatable {
        let content: Content
        let empty: [String]
        let playing: String?
    }

    /// Fills a tab only when its rows changed, so a list being read stays where it is. A time that went on changes in its row.
    private func fill(_ tab: CPListTemplate, _ content: Content, empty: [String]) {
        let now = Shown(content: content, empty: empty, playing: app.player?.session?.libraryItemId), before = shown[ObjectIdentifier(tab)]
        guard before != now else { return }
        shown[ObjectIdentifier(tab)] = now
        tab.emptyViewTitleVariants = Array(empty.prefix(1))
        tab.emptyViewSubtitleVariants = Array(empty.dropFirst())
        switch content {
        case .tiles(let lists, let color): tab.updateSections([CPListSection(items: tiles(lists, color))])
        case .rows(let sections):
            if case .rows(let old)? = before?.content, before?.playing == now.playing, CarListing.sameButForDetails(old, sections) {
                for (item, row) in zip(tab.sections.flatMap(\.items), sections.flatMap(\.rows)) { (item as? CPListItem)?.setDetailText(row.detail) }
            } else {
                tab.updateSections(self.sections(sections) { [weak self] in await self?.play($0) })
            }
        }
    }

    // MARK: The library

    /// Two columns of symbols and names. The car takes only so many in one row item.
    private func tiles(_ lists: [BookLayouts.Screen], _ color: UIColor) -> [CPListImageRowItem] {
        stride(from: 0, to: lists.count, by: CPMaximumNumberOfGridImages).map { start in
            let part = Array(lists[start..<min(lists.count, start + CPMaximumNumberOfGridImages)])
            let item = CPListImageRowItem(text: nil, condensedElements: part.map {
                CPListImageRowItemCondensedElement(image: Self.picture($0.symbol, color), imageShape: .roundedRectangle, title: $0.carTitle, subtitle: nil,
                                                   accessorySymbolName: nil)
            }, allowsMultipleLines: true)
            item.listImageRowHandler = { [weak self] _, index, done in
                Task { @MainActor in
                    await self?.open(part[index])
                    done()
                }
            }
            return item
        }
    }

    /// The symbol in the middle of a picture as large as the car wants it, so that it is not stretched to the edges.
    private static func picture(_ symbol: String, _ color: UIColor) -> UIImage {
        let size = CPListImageRowItemCondensedElement.maximumImageSize
        let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size.height * 0.6))?
            .withTintColor(color, renderingMode: .alwaysOriginal)
        return UIGraphicsImageRenderer(size: size).image { _ in
            guard let image else { return }
            image.draw(at: CGPoint(x: (size.width - image.size.width) / 2, y: (size.height - image.size.height) / 2))
        }
    }

    /// Opens what a tile stands for.
    private func open(_ list: BookLayouts.Screen) async {
        guard let library = app.library, let browse = app.browse else { return }
        let most = CPListTemplate.maximumItemCount, facts = facts(library)
        switch list {
        case .series: openShelves(list.title, browse.series)
        case .authors: openShelves(list.title, browse.authors)
        case .narrators: openShelves(list.title, browse.narrators)
        case .lists:
            if browse.lists == nil { await browse.loadLists() }
            let lists = browse.lists ?? []
            open(list.title, [CarSection(header: nil, rows: lists.prefix(most).map {
                CarRow(id: $0.id, title: $0.name, detail: bookCount($0.books.count), cover: $0.covers.first?.id)
            })]) { [weak self] id in lists.first { $0.id == id }.map { self?.openBooks($0.name, $0.books) } }
        case .downloads: open(list.title, CarListing.downloads(app.downloads.downloaded, facts, limit: most))
        default: open(list.carTitle, CarListing.library(library.books, facts, limit: most, sectionLimit: CPListTemplate.maximumSectionCount))
        }
    }

    private func openShelves(_ title: String, _ shelves: [Shelf]) {
        open(title, [CarSection(header: nil, rows: shelves.prefix(CPListTemplate.maximumItemCount).map {
            CarRow(id: $0.id, title: $0.name, detail: bookCount($0.count), cover: $0.covers.first?.id)
        })]) { [weak self] id in shelves.first { $0.id == id }.map { self?.openBooks(of: $0) } }
    }

    private func openBooks(of shelf: Shelf) {
        guard let library = app.library else { return }
        open(shelf.name, CarListing.books(of: shelf, facts(library), limit: CPListTemplate.maximumItemCount))
    }

    private func openBooks(_ title: String, _ books: [BookSummary]) {
        guard let library = app.library else { return }
        open(title, CarListing.books(books, facts(library), limit: CPListTemplate.maximumItemCount))
    }

    /// `tap` is told the row's id. Without one a tap plays the book.
    private func open(_ title: String, _ listing: [CarSection], tap: ((String) async -> Void)? = nil) {
        let list = CPListTemplate(title: title, sections: sections(listing, tap ?? { [weak self] in await self?.play($0) }))
        list.emptyViewTitleVariants = ["Nothing Here"]
        open(list)
    }

    // MARK: Rows

    private func sections(_ listing: [CarSection], _ tap: @escaping (String) async -> Void) -> [CPListSection] {
        listing.map { section in
            let items = section.rows.map { item($0, tap) }
            // Up Next has the large heading, without its symbol: the car draws that black and cuts it. A letter is for the index at the side.
            guard let header = section.header, header == PlayerPanel.upNext.title else {
                return CPListSection(items: items, header: section.header, sectionIndexTitle: section.header.flatMap { $0.count == 1 ? $0 : nil })
            }
            return CPListSection(items: items, header: header, headerSubtitle: nil, headerImage: nil, headerButton: nil, sectionIndexTitle: nil)
        }
    }

    private func item(_ row: CarRow, _ tap: @escaping (String) async -> Void) -> CPListItem {
        let kept = row.cover.flatMap { CoverStore.shared.kept(for: $0, pixels: 180) }
        let item = CPListItem(text: row.title, detailText: row.detail, image: kept.map(Self.square) ?? UIImage(systemName: "book.closed"))
        item.accessoryType = .none
        item.isPlaying = app.player?.session?.libraryItemId == row.id
        item.handler = { _, done in
            Task { @MainActor in
                await tap(row.id)
                done()
            }
        }
        if kept == nil, let cover = row.cover, let client = app.client {
            let saved = app.downloadStore
            Task {
                if let image = await CoverStore.shared.image(for: cover, pixels: 180, client: client, saved: saved) { item.setImage(Self.square(image)) }
            }
        }
        return item
    }

    /// A tall cover would make its row stand out of line with the others.
    private static func square(_ cover: UIImage) -> UIImage {
        let side = min(cover.size.width, cover.size.height)
        guard max(cover.size.width, cover.size.height) - side > 1 else { return cover }
        let format = UIGraphicsImageRendererFormat()
        format.scale = cover.scale
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            cover.draw(at: CGPoint(x: (side - cover.size.width) / 2, y: (side - cover.size.height) / 2))
        }
    }

    private func play(_ bookID: String) async {
        guard let player = app.player else { return }
        await player.play(bookID)
        if player.session?.libraryItemId == bookID {
            // The driver may have opened it while the book was on its way.
            guard let interface, !interface.templates.contains(CPNowPlayingTemplate.shared) else { return }
            interface.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: Self.done)
        } else if let failure = player.failure {
            let alert = CPAlertTemplate(titleVariants: [failure], actions: [
                CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
                    self?.interface?.dismissTemplate(animated: true) { _, _ in
                        Task { @MainActor in
                            self?.closeOldLists()
                            await self?.app.serverMayBeGone()
                        }
                    }
                },
            ])
            interface?.presentTemplate(alert, animated: true, completion: Self.done)
        }
    }

    // MARK: Now Playing

    /// The system screen draws title, cover, time and play controls from the lock screen info;
    /// Unfold adds a speed button.
    private func setUpNowPlaying() {
        let rate = CPNowPlayingPlaybackRateButton { [weak self] _ in
            MainActor.assumeIsolated {
                guard let player = self?.app.player else { return }
                player.setSpeed(CarListing.nextSpeed(after: player.speed))
            }
        }
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([rate])
    }
}

private extension BookLayouts.Screen {
    var carTitle: String { self == .books ? "All Books" : title }
}
