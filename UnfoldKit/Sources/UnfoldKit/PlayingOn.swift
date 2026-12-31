import Foundation

extension Player {
    /// Puts Up Next and its downloads to work: the next book plays at the end of one, and what is heard
    /// decides what comes to the device and what leaves it. Call it once, as the account opens. What
    /// was told of a changed list before is still told.
    public func playOn(with upNext: UpNextModel, downloads: AheadDownloads, library: LibraryModel) {
        onOpen = {
            upNext.opened($0)
            // It may have taken the speed of the series.
            library.readSpeeds()
        }
        onSpeed = { library.readSpeeds() }
        bookBefore = { upNext.bookBefore($0) }
        nextBook = { upNext.next(whenSleepIs: $0) }
        onPlace = {
            let turns = library.turns
            library.note($0)
            downloads.heard($0)
            if library.turns != turns { upNext.placesTurned() }
        }
        library.onTakenOff = { upNext.placesTurned() }
        onEnded = { downloads.check() }
        upNext.loadedBook = { [weak self] in self?.session?.libraryItemId }
        let told = upNext.onChange
        upNext.onChange = { [weak downloads] in
            told?($0)
            downloads?.check()
        }
    }
}
