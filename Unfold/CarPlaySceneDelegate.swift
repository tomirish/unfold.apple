import CarPlay
import UnfoldKit

/// Unfold in the car (and on HomeView): Continue Listening, Up Next, the library and what is
/// downloaded, and the system Now Playing screen. Everything comes from the same models the phone uses.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPTabBarTemplateDelegate {
    private var interface: CPInterfaceController?
    /// What each tab holds now.
    private var shown: [ObjectIdentifier: Shown] = [:]
    private var isFollowing = false
    var app = AppModel.shared
    let continueTab = CPListTemplate(title: "Continue", sections: [])
    let upNextTab = CPListTemplate(title: "Up Next", sections: [])
    let libraryTab = CPListTemplate(title: "Library", sections: [])
    let downloadedTab = CPListTemplate(title: "Downloaded", sections: [])

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        interface = interfaceController
        app.carSigns.insert(.screen)
        continueTab.tabImage = UIImage(systemName: "play.circle")
        upNextTab.tabImage = UIImage(systemName: "list.bullet")
        libraryTab.tabImage = UIImage(systemName: "books.vertical")
        downloadedTab.tabImage = UIImage(systemName: "arrow.down.circle")
        let tabs = CPTabBarTemplate(templates: tabs(most: CPTabBarTemplate.maximumTabCount))
        tabs.delegate = self
        interfaceController.setRootTemplate(tabs, animated: false, completion: nil)
        setUpNowPlaying()
        Task { await fillLists() }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        interface = nil
        app.carSigns.remove(.screen)
    }

    func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
        Task { await reload() }
    }

    private var allTabs: [CPListTemplate] { [continueTab, upNextTab, libraryTab, downloadedTab] }

    /// One tab more than the car takes ends Unfold there and then. Where there are fewer places the
    /// library goes first: a long list is the least use to a driver.
    func tabs(most: Int) -> [CPListTemplate] {
        Array((allTabs.count <= most ? allTabs : [continueTab, upNextTab, downloadedTab]).prefix(most))
    }

    // MARK: Lists

    /// The car can open Unfold with no window, so it starts the account itself.
    func fillLists() async {
        await app.start()
        followSignIn()
        if !isFollowing { followUpNext() }
        await reload()
    }

    /// The list changes with every book that ends, and when a book is added on the phone.
    private func followUpNext() {
        isFollowing = true
        withObservationTracking { showUpNext() } onChange: { [weak self] in
            Task { @MainActor in self?.followUpNext() }
        }
    }

    /// Fills the lists again each time someone signs in or out.
    private func followSignIn() {
        withObservationTracking { _ = app.library } onChange: { [weak self] in
            Task { @MainActor in
                self?.followSignIn()
                await self?.reload()
            }
        }
    }

    private func reload() async {
        guard let library = app.library, let client = app.client else {
            shown = [:]
            for tab in allTabs {
                tab.emptyViewTitleVariants = [app.isLocked ? "Unlock Your iPhone" : "Sign In on iPhone"]
                tab.emptyViewSubtitleVariants = []
                tab.updateSections([])
            }
            return
        }
        for tab in allTabs {
            tab.emptyViewTitleVariants = ["No Books"]
            tab.emptyViewSubtitleVariants = ["Nothing here yet."]
        }
        upNextTab.emptyViewTitleVariants = ["Nothing Up Next"]
        upNextTab.emptyViewSubtitleVariants = ["Add books on your iPhone."]
        showUpNext()
        // What is on the phone needs no server, so it never waits for one.
        show(CarListing.downloaded(app.downloads.downloaded, limit: CPListTemplate.maximumItemCount), in: downloadedTab, client)
        if !library.books.isEmpty { showLibrary(library, client) }
        await library.load(ifOlderThan: Self.oldAfter)
        guard library === app.library else { return }
        showLibrary(library, client)
        if library.couldNotLoad {
            libraryTab.emptyViewTitleVariants = [library.error == .offline ? "No Connection" : "Can't Load Books"]
            libraryTab.emptyViewSubtitleVariants = ["Downloaded books still play."]
        }
    }

    private func showUpNext() {
        guard let upNext = app.upNext, let library = app.library, let client = app.client else { return }
        let listing = CarListing.upNext(picked: upNext.picked, fromSeries: upNext.fromSeries, seriesName: upNext.seriesName,
                                        progress: library.progress, speed: library.speed, limit: CPListTemplate.maximumItemCount,
                                        downloaded: Set(app.downloads.downloaded.map(\.id)), isOffline: library.error == .offline)
        show(listing, in: upNextTab, client)
    }

    private static let oldAfter: TimeInterval = 300

    private func showLibrary(_ library: LibraryModel, _ client: ABSClient) {
        let most = CPListTemplate.maximumItemCount
        show(CarListing.continueListening(library.continueListening, progress: library.progress, speed: library.speed, limit: most), in: continueTab, client)
        show(CarListing.library(library.books, limit: most, sectionLimit: CPListTemplate.maximumSectionCount), in: libraryTab, client)
    }

    /// Fills a tab only when its rows changed, so a list being read stays where it is.
    private func show(_ listing: [CarSection], in tab: CPListTemplate, _ client: ABSClient) {
        let playing = app.player?.session?.libraryItemId
        let now = Shown(listing: listing, playing: playing)
        guard shown[ObjectIdentifier(tab)] != now else { return }
        shown[ObjectIdentifier(tab)] = now
        tab.updateSections(sections(listing, client))
    }

    private struct Shown: Equatable {
        let listing: [CarSection]
        let playing: String?
    }

    private func sections(_ listing: [CarSection], _ client: ABSClient) -> [CPListSection] {
        listing.map { section in
            CPListSection(items: section.rows.map { item($0, client) }, header: section.header, sectionIndexTitle: section.header)
        }
    }

    private func item(_ row: CarRow, _ client: ABSClient) -> CPListItem {
        let kept = CoverStore.shared.kept(for: row.id, pixels: 180)
        let item = CPListItem(text: row.title, detailText: row.detail, image: kept ?? UIImage(systemName: "book.closed"))
        item.accessoryType = .none
        item.isPlaying = app.player?.session?.libraryItemId == row.id
        item.handler = { [weak self] _, done in
            Task { @MainActor in
                await self?.play(row.id)
                done()
            }
        }
        if kept == nil {
            let saved = app.downloadStore
            Task {
                if let image = await CoverStore.shared.image(for: row.id, pixels: 180, client: client, saved: saved) { item.setImage(image) }
            }
        }
        return item
    }

    private func play(_ bookID: String) async {
        guard let player = app.player else { return }
        await player.play(bookID)
        if player.session?.libraryItemId == bookID {
            interface?.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
        } else if let failure = player.failure {
            let alert = CPAlertTemplate(titleVariants: [failure], actions: [
                CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
                    self?.interface?.dismissTemplate(animated: true, completion: nil)
                },
            ])
            interface?.presentTemplate(alert, animated: true, completion: nil)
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
