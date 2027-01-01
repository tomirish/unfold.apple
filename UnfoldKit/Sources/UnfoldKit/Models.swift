import Foundation

/// GET /status: who answers at this address, and how it lets people in.
public struct ServerStatus: Decodable, Sendable, Equatable {
    public static let minimumVersion = "2.26.0"

    public let app: String?
    public let serverVersion: String?
    public let isInit: Bool?
    public let authMethods: [String]?

    /// Throws unless this is an Audiobookshelf new enough, with password sign-in on.
    public func check() throws(ABSError) {
        guard app == "audiobookshelf" else { throw .notAudiobookshelf }
        guard let version = serverVersion else { throw .serverTooOld("of unknown version") }
        guard Self.version(version, isAtLeast: Self.minimumVersion) else { throw .serverTooOld(version) }
        guard authMethods?.contains("local") == true else { throw .noPasswordSignIn }
    }

    static func version(_ a: String, isAtLeast b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            let core = s.split(separator: "-").first.map(String.init) ?? s
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return true
    }
}

/// What Unfold keeps after signing in. Lives in the Keychain, never anywhere else.
public struct Credentials: Codable, Sendable, Equatable {
    public var server: ServerAddress
    public var userID: String
    public var username: String
    public var isAdmin: Bool
    public var accessToken: String
    public var refreshToken: String

    public init(server: ServerAddress, userID: String, username: String, isAdmin: Bool,
                accessToken: String, refreshToken: String) {
        self.server = server
        self.userID = userID
        self.username = username
        self.isAdmin = isAdmin
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }
}

/// Whose credentials these are: one person on one server.
public struct Account: Sendable, Equatable {
    public let server: ServerAddress
    public let userID: String
}

extension Credentials {
    public var account: Account { Account(server: server, userID: userID) }
}

/// POST /login and POST /auth/refresh both answer with the user and its tokens.
struct LoginResponse: Decodable {
    struct User: Decodable {
        let id: String
        let username: String
        let type: String
        let accessToken: String?
        let refreshToken: String?
    }
    let user: User
}

public struct Library: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let mediaType: String
}

struct LibrariesResponse: Decodable {
    let libraries: [Library]
}

/// One book as the library lists show it.
public struct BookSummary: Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let author: String
    public let duration: Double
    /// When the book reached the server, in milliseconds since 1970 (Audiobookshelf's unit).
    public let addedAt: Double
    /// The series it is in, as the server writes them in one line. Empty for none.
    public let seriesName: String
    /// Its narrators in one line. Empty for none.
    public let narrator: String
    /// False when the server has no picture for it, so there is nothing to ask for.
    public let hasCover: Bool
    /// False when the server has lost the files, or there is no audio among them.
    public let isPlayable: Bool
    /// The room its audio takes, in bytes. 0 when the server doesn't say.
    public let size: Int64
    /// A PDF to read, with no audio.
    public let isPDF: Bool
    /// It has a PDF or an ebook. Only a download says so: the server's lists don't name what comes with an audiobook.
    public let hasEbook: Bool

    /// Said where the time left would stand.
    public static let noAudio = "No audio on your server"

    public init(id: String, title: String, author: String, duration: Double, addedAt: Double = 0, seriesName: String = "",
                narrator: String = "", hasCover: Bool = true, isPlayable: Bool = true, size: Int64 = 0, isPDF: Bool = false, hasEbook: Bool = false) {
        self.id = id
        self.title = title
        self.author = author
        self.duration = duration
        self.addedAt = addedAt
        self.seriesName = seriesName
        self.narrator = narrator
        self.hasCover = hasCover
        self.isPlayable = isPlayable
        self.size = size
        self.isPDF = isPDF
        self.hasEbook = hasEbook
    }
}

/// A library item as the list endpoints send it (minified), cut down to what Unfold reads.
struct RawItem: Decodable {
    struct Media: Decodable {
        struct Metadata: Decodable {
            let title: BookTitle?
            let authorName: String?
            let narratorName: String?
            let description: String?
            let seriesName: String?
            let series: SeriesField?
        }
        let metadata: Metadata
        let coverPath: String?
        let duration: Double?
        let size: Int64?
        let tracks: [AudioTrack]?
        let chapters: [Chapter]?
        let ebookFile: Lenient<RawFile>?
        /// A list names the main ebook's kind alone.
        let ebookFormat: String?
        let numTracks: Int?
        let audioFiles: [AnyFile]?

        struct AnyFile: Decodable { init(from decoder: any Decoder) {} }

        /// The server says how many there are, in one way or another. Else a length says it.
        var hasAudio: Bool {
            if numTracks == 0 || audioFiles?.isEmpty == true || tracks?.isEmpty == true { return false }
            return numTracks != nil || audioFiles != nil || tracks != nil || duration ?? 0 > 0
        }
    }
    let id: String
    let media: Media
    let libraryFiles: [Lenient<RawFile>]?
    let userMediaProgress: Lenient<MediaProgress>?
    let addedAt: Double?
    let isMissing: Bool?
    let isInvalid: Bool?

    var summary: BookSummary {
        BookSummary(id: id, title: media.metadata.title?.wrappedValue ?? "Untitled",
                    author: media.metadata.authorName ?? "", duration: media.duration ?? 0, addedAt: addedAt ?? 0,
                    seriesName: media.metadata.seriesName ?? "", narrator: media.metadata.narratorName ?? "",
                    hasCover: media.coverPath != nil,
                    isPlayable: isMissing != true && isInvalid != true && media.duration ?? 0 > 0, size: media.size ?? 0,
                    isPDF: BookKind(hasAudio: media.hasAudio, hasPDF: media.ebookFormat?.lowercased() == "pdf") == .pdf)
    }
}

public struct ItemPage: Sendable {
    public let books: [BookSummary]
    public let total: Int
}

struct RawItemPage: Decodable {
    let results: [RawItem]
    let total: Int
}

struct InProgressResponse: Decodable {
    let libraryItems: [RawItem]
}

/// Where someone is in a book, as the server keeps it. The server can leave out the book and the
/// length on rows it migrated.
public struct MediaProgress: Decodable, Sendable, Equatable {
    public let libraryItemId: String?
    public let currentTime: Double
    public let duration: Double?
    public let isFinished: Bool
    /// When the place last changed, in milliseconds since 1970 by the server's clock.
    public let lastUpdate: Double?
    /// Taken off Continue Listening. The server forgets it once the place changes.
    let hideFromContinueListening: Bool?
    /// When the book was finished, in milliseconds since 1970.
    let finishedAt: Double?

    public init(libraryItemId: String?, currentTime: Double, duration: Double?, isFinished: Bool, lastUpdate: Double? = nil,
                isHidden: Bool? = nil, finishedAt: Double? = nil) {
        hideFromContinueListening = isHidden
        self.finishedAt = finishedAt
        self.libraryItemId = libraryItemId
        self.currentTime = currentTime
        self.duration = duration
        self.isFinished = isFinished
        self.lastUpdate = lastUpdate
    }

    /// Heard in part.
    var isBegun: Bool { !isFinished && currentTime > 0 }

    /// Heard for less than a minute and then taken off Continue Listening.
    var isPutAway: Bool { isBegun && currentTime < 60 && hideFromContinueListening == true }
}

/// A value that is nil when it can't be read, so one odd row never costs the rest of an answer.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

struct MeResponse: Decodable {
    private let mediaProgress: [Lenient<MediaProgress>]
    private let bookmarks: [Lenient<Bookmark>]?

    var progressRows: [MediaProgress] { mediaProgress.compactMap(\.value) }
    var bookmarkRows: [Bookmark] { (bookmarks ?? []).compactMap(\.value) }
}

/// One audio file of a book. `index` is the server's own track number (from 1).
public struct AudioTrack: Codable, Sendable, Equatable {
    public let index: Int
    public let duration: Double
    public let mimeType: String?
    /// The server's path for this file ("/api/items/<id>/file/<ino>"); used for downloads.
    public let contentUrl: String?

    public init(index: Int, duration: Double, mimeType: String? = nil, contentUrl: String? = nil) {
        self.index = index
        self.duration = duration
        self.mimeType = mimeType
        self.contentUrl = contentUrl
    }

    /// The file extension to save this track under.
    public var fileExtension: String {
        switch mimeType {
        case "audio/mpeg": "mp3"
        case "audio/mp4", "audio/x-m4a": "m4a"
        case "audio/x-m4b": "m4b"
        case "audio/aac": "aac"
        case "audio/flac", "audio/x-flac": "flac"
        case "audio/ogg": "ogg"
        default: "audio"
        }
    }

    /// The kind of file, as people write it: "OGG", or "WMA" for "audio/x-ms-wma".
    var typeName: String? {
        mimeType?.split(separator: "/").last?.split(separator: "-").last.map { $0.uppercased() }
    }
}

/// A book with what the book screen shows.
public struct Book: Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    public let author: String
    public let narrator: String
    public let summary: String
    public let duration: Double
    public let progress: MediaProgress?
    public let chapters: [Chapter]
    public let tracks: [AudioTrack]
    /// The room its audio takes, in bytes. 0 when the server doesn't say.
    public var size: Int64 = 0
    public var series: [SeriesPlace] = []
    /// What comes with it beside the audio.
    public var extras: [BookFile] = []
    public var hasAudio = true

    public var kind: BookKind { BookKind(hasAudio: hasAudio, hasPDF: extras.contains(where: \.isPDF)) }
}

extension RawItem {
    var book: Book {
        Book(id: id, title: media.metadata.title?.wrappedValue ?? "Untitled", author: media.metadata.authorName ?? "",
             narrator: media.metadata.narratorName ?? "", summary: PlainText.from(html: media.metadata.description ?? ""),
             duration: media.duration ?? 0, progress: userMediaProgress?.value, chapters: media.chapters ?? [], tracks: media.tracks ?? [],
             size: media.size ?? 0,
             series: (media.metadata.series?.all ?? []).map { SeriesPlace(id: $0.id, name: $0.name ?? "", number: $0.sequence) }, extras: extras,
             hasAudio: media.hasAudio)
    }
}

/// What this phone tells the server about itself when it starts playing.
public struct DeviceInfo: Codable, Sendable, Equatable {
    public let deviceId: String
    public let clientName: String
    public let clientVersion: String
    public let manufacturer: String
    public let model: String

    public init(deviceId: String, clientVersion: String, model: String) {
        self.deviceId = deviceId
        self.clientName = "AudioLibrary"
        self.clientVersion = clientVersion
        self.manufacturer = "Apple"
        self.model = model
    }
}

struct PlayRequest: Encodable {
    static let supportedMimeTypes = ["audio/mpeg", "audio/mp4", "audio/x-m4b", "audio/aac", "audio/flac"]

    let deviceInfo: DeviceInfo
    let forceDirectPlay = true
    let mediaPlayer = "AVPlayer"
    let supportedMimeTypes = PlayRequest.supportedMimeTypes
}

/// A chapter: where it starts and ends in the book. Audiobookshelf makes one per file when a book
/// has none of its own.
public struct Chapter: Codable, Sendable, Equatable, Identifiable {
    public let id: Int
    public let start: Double
    public let end: Double
    public let title: String

    public init(id: Int, start: Double, end: Double, title: String) {
        self.id = id
        self.start = start
        self.end = end
        self.title = title
    }

    public var duration: Double { max(0, end - start) }
}

extension Array where Element == Chapter {
    /// The index of the chapter playing at `time`, or nil for a book without chapters.
    public func index(at time: Double) -> Int? {
        guard !isEmpty else { return nil }
        return lastIndex { $0.start <= time + 0.001 } ?? 0
    }

    /// Where the chapter playing at `time` starts and ends. It goes on to where the next one starts,
    /// the last one to the end of the book and the first one from its beginning: a chapter's own end
    /// may leave a gap or run into the next. Nil when chapters say no more than the book does: there
    /// are none, or one, or this one has no length.
    public func span(at time: Double, in duration: Double) -> ClosedRange<Double>? {
        guard count > 1, let index = index(at: time) else { return nil }
        let start = index == 0 ? 0 : self[index].start
        let end = Swift.min(self[(index + 1)...].first { $0.start > start }?.start ?? duration, duration)
        return end > start ? start...end : nil
    }
}

/// An open listening session: the server's record of this play, and the tracks to stream.
public struct PlaybackSession: Decodable, Sendable, Equatable {
    public let id: String
    public let libraryItemId: String
    public let displayTitle: String?
    public let displayAuthor: String?
    public let currentTime: Double
    public let duration: Double
    public let audioTracks: [AudioTrack]
    public let chapters: [Chapter]
    /// What comes with the book beside the audio.
    public let extras: [BookFile]

    public init(id: String, libraryItemId: String, displayTitle: String?, displayAuthor: String?,
                currentTime: Double, duration: Double, audioTracks: [AudioTrack], chapters: [Chapter] = [], extras: [BookFile] = []) {
        self.id = id
        self.libraryItemId = libraryItemId
        self.displayTitle = displayTitle
        self.displayAuthor = displayAuthor
        self.currentTime = currentTime
        self.duration = duration
        self.audioTracks = audioTracks
        self.chapters = chapters
        self.extras = extras
    }

    enum CodingKeys: String, CodingKey {
        case id, libraryItemId, displayTitle, displayAuthor, currentTime, duration, audioTracks, chapters, libraryItem
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        libraryItemId = try c.decode(String.self, forKey: .libraryItemId)
        displayTitle = try c.decodeIfPresent(BookTitle.self, forKey: .displayTitle)?.wrappedValue
        displayAuthor = try c.decodeIfPresent(String.self, forKey: .displayAuthor)
        currentTime = try c.decodeIfPresent(Double.self, forKey: .currentTime) ?? 0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        audioTracks = try c.decodeIfPresent([AudioTrack].self, forKey: .audioTracks) ?? []
        chapters = try c.decodeIfPresent([Chapter].self, forKey: .chapters) ?? []
        extras = try c.decodeIfPresent(Lenient<RawItem>.self, forKey: .libraryItem)?.value?.extras ?? []
    }
}

/// A place someone marked in a book. The server knows a bookmark by its book and its time.
public struct Bookmark: Codable, Sendable, Equatable, Identifiable {
    public let libraryItemId: String
    public let time: Double
    public let title: String
    public let createdAt: Double?

    public var id: String { "\(libraryItemId)@\(time)" }

    public init(libraryItemId: String, time: Double, title: String, createdAt: Double? = nil) {
        self.libraryItemId = libraryItemId
        self.time = time
        self.title = title
        self.createdAt = createdAt
    }
}

struct FinishBody: Encodable {
    let isFinished: Bool
    let finishedAt: Double?
}

struct SyncBody: Encodable {
    let currentTime: Double
    let timeListened: Double
    let duration: Double
}

extension MediaProgress? {
    /// What the button that plays a book says, wherever it has a word.
    public var playWord: String {
        guard let self else { return "Play" }
        return self.isFinished ? "Listen Again" : self.isBegun ? "Resume" : "Play"
    }
}
