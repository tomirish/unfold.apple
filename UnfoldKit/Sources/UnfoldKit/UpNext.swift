import Foundation

/// A book in Up Next.
public struct UpNextBook: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    @BookTitle public var title: String
    public let author: String
    public let duration: Double
    /// The room its audio takes on the server, in bytes.
    public let size: Int64
    /// The series it is in, as the server writes them in one line. Empty for none.
    let seriesName: String
    /// False when the server has lost the files, or there is no audio among them.
    let isPlayable: Bool

    public init(id: String, title: String, author: String, duration: Double, size: Int64 = 0, seriesName: String = "",
                isPlayable: Bool = true) {
        self.id = id
        _title = BookTitle(wrappedValue: title)
        self.author = author
        self.duration = duration
        self.size = size
        self.seriesName = seriesName
        self.isPlayable = isPlayable
    }

    /// Said of one that is not on the device while there is no connection.
    public static let needsConnection = "Needs a connection"

    /// The line under its title: who wrote it and what is left of it.
    public func line(left: String) -> String { [author, duration > 0 ? left : ""].filter { !$0.isEmpty }.joined(separator: " · ") }

    public var summary: BookSummary { BookSummary(id: id, title: title, author: author, duration: duration) }
}

/// A playlist on the server, which belongs to one person and one library, or a collection, which
/// everyone with the library has.
public struct Playlist: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    let description: String?
    let createdAt: Double
    /// Every book in it, those that can't be read included.
    let bookIDs: [String]
    public let books: [UpNextBook]

    static let upNextName = "Up Next"
    /// How Unfold knows its own playlist: the name is the listener's to change, or to have used already.
    static let mark = "The books up next in Unfold."

    public var isUpNext: Bool { description?.contains(Self.mark) == true }
}

/// A series a book is in.
public struct SeriesRef: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    let libraryID: String
}

/// A book with its number in a series.
struct SeriesBook: Codable, Sendable, Equatable {
    let book: UpNextBook
    let number: SeriesNumber?
}

/// The playlist and series calls, so tests can stand in for the server.
protocol UpNextAPI: Sendable {
    func playlists(in libraryID: String) async throws -> [Playlist]
    func collections(in libraryID: String) async throws -> [Playlist]
    func playlist(_ id: String) async throws -> Playlist
    func createUpNext(in libraryID: String, with bookIDs: [String]) async throws -> Playlist
    func add(_ bookIDs: [String], to playlistID: String) async throws -> Playlist
    func remove(_ bookIDs: [String], from playlistID: String) async throws
    func reorder(_ playlistID: String, to bookIDs: [String]) async throws -> Playlist
    func deletePlaylist(_ id: String) async throws
    func series(of bookID: String) async throws -> [SeriesRef]
    func books(in series: SeriesRef) async throws -> [SeriesBook]
}

extension ABSClient: UpNextAPI {
    /// Everyone may have playlists; the server gives each person only their own.
    public func playlists(in libraryID: String) async throws -> [Playlist] {
        try decode(PlaylistsResponse.self, try await get("api/libraries/\(libraryID)/playlists")).results.compactMap { $0.value?.playlist }
    }

    func collections(in libraryID: String) async throws -> [Playlist] {
        try decode(CollectionsResponse.self, try await get("api/libraries/\(libraryID)/collections")).results.compactMap { $0.value?.playlist }
    }

    func playlist(_ id: String) async throws -> Playlist {
        try decode(RawPlaylist.self, try await get("api/playlists/\(id)")).playlist
    }

    func createUpNext(in libraryID: String, with bookIDs: [String]) async throws -> Playlist {
        let new = NewPlaylist(name: Playlist.upNextName, description: Playlist.mark, libraryId: libraryID, items: PlaylistItems(bookIDs).items)
        return try decode(RawPlaylist.self, try await post("api/playlists", json: new)).playlist
    }

    /// Books already in it are left where they are.
    func add(_ bookIDs: [String], to playlistID: String) async throws -> Playlist {
        try decode(RawPlaylist.self, try await post("api/playlists/\(playlistID)/batch/add", json: PlaylistItems(bookIDs))).playlist
    }

    /// Books no longer in it are passed over. The server deletes a playlist with its last book.
    func remove(_ bookIDs: [String], from playlistID: String) async throws {
        _ = try await post("api/playlists/\(playlistID)/batch/remove", json: PlaylistItems(bookIDs))
    }

    /// The server takes exactly the books the playlist holds, in another order; else it answers 400.
    func reorder(_ playlistID: String, to bookIDs: [String]) async throws -> Playlist {
        try decode(RawPlaylist.self, try await send("PATCH", "api/playlists/\(playlistID)", body: PlaylistItems(bookIDs))).playlist
    }

    func deletePlaylist(_ id: String) async throws {
        _ = try await send("DELETE", "api/playlists/\(id)")
    }

    /// The lists name a book's series but leave out which they are; the book itself says.
    func series(of bookID: String) async throws -> [SeriesRef] {
        let item = try decode(RawListed.self, try await get("api/items/\(bookID)", query: [URLQueryItem(name: "expanded", value: "1")]))
        guard let library = item.libraryId else { return [] }
        return (item.media.metadata.series?.all ?? []).map { SeriesRef(id: $0.id, name: $0.name ?? "", libraryID: library) }
    }

    func books(in series: SeriesRef) async throws -> [SeriesBook] {
        let data = try await get("api/libraries/\(series.libraryID)/items", query: [
            URLQueryItem(name: "filter", value: "series.\(Data(series.id.utf8).base64EncodedString())"),
            URLQueryItem(name: "minified", value: "1"),
            URLQueryItem(name: "limit", value: "0"),
        ])
        return try decode(SeriesResponse.self, data).results.compactMap(\.value).map { item in
            SeriesBook(book: item.book, number: item.media.metadata.series?.all.first { $0.id == series.id }?.sequence.flatMap(SeriesNumber.init))
        }
    }
}

// MARK: What the server sends and gets

private struct PlaylistItems: Encodable {
    struct Item: Encodable { let libraryItemId: String }
    let items: [Item]
    init(_ bookIDs: [String]) { items = bookIDs.map(Item.init) }
}

private struct NewPlaylist: Encodable {
    let name: String
    let description: String
    let libraryId: String
    let items: [PlaylistItems.Item]
}

private struct PlaylistsResponse: Decodable {
    let results: [Lenient<RawPlaylist>]
}

private struct CollectionsResponse: Decodable {
    struct Collection: Decodable {
        let id: String
        let name: String?
        let books: [Lenient<RawListed>]

        var playlist: Playlist {
            let books = books.compactMap { $0.value?.book }
            return Playlist(id: id, name: name ?? "", description: nil, createdAt: 0, bookIDs: books.map(\.id), books: books)
        }
    }
    let results: [Lenient<Collection>]
}

private struct SeriesResponse: Decodable {
    let results: [Lenient<RawListed>]
}

private struct RawPlaylist: Decodable {
    struct Item: Decodable {
        let libraryItemId: String
        let libraryItem: Lenient<RawListed>?
    }
    let id: String
    let name: String?
    let description: String?
    let createdAt: Double?
    let items: [Item]

    var playlist: Playlist {
        Playlist(id: id, name: name ?? "", description: description, createdAt: createdAt ?? 0,
                 bookIDs: items.map(\.libraryItemId), books: items.compactMap { $0.libraryItem?.value?.book })
    }
}

/// The series of a book: a list when it is all of them, one alone in a list of that series' books.
struct SeriesField: Decodable {
    struct Series: Decodable {
        let id: String
        let name: String?
        let sequence: String?
    }
    let all: [Series]

    init(from decoder: any Decoder) throws {
        let field = try decoder.singleValueContainer()
        all = (try? field.decode([Lenient<Series>].self).compactMap(\.value)) ?? (try? field.decode(Series.self)).map { [$0] } ?? []
    }
}

/// A book as playlists, series and its own page all send it.
private struct RawListed: Decodable {
    struct Media: Decodable {
        struct Metadata: Decodable {
            let title: String?
            let authorName: String?
            let seriesName: String?
            let series: SeriesField?
        }
        let metadata: Metadata
        let duration: Double?
        let size: Int64?
    }

    let id: String
    let libraryId: String?
    let isMissing: Bool?
    let isInvalid: Bool?
    let media: Media

    var book: UpNextBook {
        UpNextBook(id: id, title: media.metadata.title ?? "Untitled", author: media.metadata.authorName ?? "",
                   duration: media.duration ?? 0, size: media.size ?? 0, seriesName: media.metadata.seriesName ?? "",
                   isPlayable: isMissing != true && isInvalid != true && media.duration ?? 0 > 0)
    }
}

// MARK: The order of a series

/// A book's number in a series, which the server keeps as text: "2", "1.5", "1-3" for three in one.
struct SeriesNumber: Codable, Sendable, Equatable {
    let first: Double
    let last: Double

    /// Nil for a text that doesn't begin with a number: where such a book belongs is anyone's guess.
    init?(_ text: String) {
        // Nearly all of them, and a pattern search takes a hundred times as long.
        if !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }), let number = Double(text) {
            first = number
            last = number
            return
        }
        guard let match = text.firstMatch(of: /^\s*#?(-?\d*\.?\d+)(?:\s*[-–]\s*(\d*\.?\d+))?/), let first = Double(match.1) else { return nil }
        self.first = first
        self.last = max(first, match.2.flatMap { Double($0) } ?? first)
    }
}

enum SeriesOrder {
    /// The books that come after one, by number. Left out: books heard to the end, books that can't
    /// play, books without a number, and a second edition of a number already there. For a listener
    /// who hears the series `isAgain`, finished books count like any other.
    static func following(_ bookID: String, in books: [SeriesBook], isAgain: Bool = false, place: (String) -> MediaProgress?) -> [UpNextBook] {
        guard var reached = books.first(where: { $0.book.id == bookID })?.number?.last else { return [] }
        // Of two with the same number, the one heard counts, then the one begun.
        func rank(_ book: UpNextBook) -> Int {
            guard let place = place(book.id) else { return 2 }
            return place.isFinished ? 0 : place.currentTime > 0 ? 1 : 2
        }
        let ordered = books.compactMap { entry in entry.number.map { (book: entry.book, number: $0, rank: rank(entry.book)) } }
            .filter { $0.rank == 0 || $0.book.isPlayable }
            .sorted { ($0.number.first, $0.rank, $0.number.last, $0.book.title) < ($1.number.first, $1.rank, $1.number.last, $1.book.title) }
        var following: [UpNextBook] = []
        for entry in ordered where entry.number.first > reached {
            reached = entry.number.last
            if entry.rank > 0 || (isAgain && entry.book.isPlayable) { following.append(entry.book) }
        }
        return following
    }
}
