import CarPlay
import UnfoldKit

/// Unfold in the car (and on HomeView): Continue Listening, the library and what is downloaded,
/// and the system Now Playing screen. Everything comes from the same models the phone uses.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPTabBarTemplateDelegate {
    private var interface: CPInterfaceController?
    private let app = AppModel.shared
    private let continueTab = CPListTemplate(title: "Continue", sections: [])
    private let libraryTab = CPListTemplate(title: "Library", sections: [])
    private let downloadedTab = CPListTemplate(title: "Downloaded", sections: [])

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        interface = interfaceController
        continueTab.tabImage = UIImage(systemName: "play.circle")
        libraryTab.tabImage = UIImage(systemName: "books.vertical")
        downloadedTab.tabImage = UIImage(systemName: "arrow.down.circle")
        for tab in [continueTab, libraryTab, downloadedTab] {
            tab.emptyViewSubtitleVariants = ["Nothing here yet."]
        }
        let tabs = CPTabBarTemplate(templates: [continueTab, libraryTab, downloadedTab])
        tabs.delegate = self
        interfaceController.setRootTemplate(tabs, animated: false, completion: nil)
        setUpNowPlaying()
        Task { await reload() }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        interface = nil
    }

    func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
        Task { await reload() }
    }

    // MARK: Lists

    private func reload() async {
        guard let library = app.library, let client = app.client else {
            for tab in [continueTab, libraryTab, downloadedTab] {
                tab.emptyViewTitleVariants = ["Sign In on iPhone"]
                tab.updateSections([])
            }
            return
        }
        if library.books.isEmpty { await library.load() }
        let most = CPListTemplate.maximumItemCount
        continueTab.updateSections(sections(CarListing.continueListening(library.continueListening,
                                                                          progress: library.progress, limit: most), client))
        libraryTab.updateSections(sections(CarListing.library(library.books, limit: most,
                                                              sectionLimit: CPListTemplate.maximumSectionCount), client))
        downloadedTab.updateSections(sections(CarListing.downloaded(app.downloads.downloaded, limit: most), client))
        if library.books.isEmpty, library.error == .offline {
            libraryTab.emptyViewTitleVariants = ["No Connection"]
            libraryTab.emptyViewSubtitleVariants = ["Downloaded books still play."]
        }
    }

    private func sections(_ listing: [CarSection], _ client: ABSClient) -> [CPListSection] {
        listing.map { section in
            CPListSection(items: section.rows.map { item($0, client) }, header: section.header, sectionIndexTitle: section.header)
        }
    }

    private func item(_ row: CarRow, _ client: ABSClient) -> CPListItem {
        let item = CPListItem(text: row.title, detailText: row.detail, image: UIImage(systemName: "book.closed"))
        item.accessoryType = .none
        item.isPlaying = app.player?.session?.libraryItemId == row.id
        item.handler = { [weak self] _, done in
            Task { @MainActor in
                await self?.play(row.id)
                done()
            }
        }
        let saved = app.downloadStore.coverURL(for: row.id)
        Task { @MainActor in
            if let data = try? Data(contentsOf: saved), let image = UIImage(data: data) {
                item.setImage(image)
            } else if let data = try? await client.cover(of: row.id, width: 180), let image = UIImage(data: data) {
                item.setImage(image)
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
