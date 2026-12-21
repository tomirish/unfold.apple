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

    public init(id: String, title: String, author: String, duration: Double) {
        self.id = id
        self.title = title
        self.author = author
        self.duration = duration
    }
}

/// A library item as the list endpoints send it (minified), cut down to what Unfold reads.
struct RawItem: Decodable {
    struct Media: Decodable {
        struct Metadata: Decodable {
            let title: String?
            let authorName: String?
            let narratorName: String?
            let description: String?
        }
        let metadata: Metadata
        let duration: Double?
        let tracks: [AudioTrack]?
    }
    let id: String
    let media: Media
    let userMediaProgress: MediaProgress?

    var summary: BookSummary {
        BookSummary(id: id, title: media.metadata.title ?? "Untitled",
                    author: media.metadata.authorName ?? "", duration: media.duration ?? 0)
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

/// Where someone is in a book, as the server keeps it.
public struct MediaProgress: Decodable, Sendable, Equatable {
    public let libraryItemId: String
    public let currentTime: Double
    public let duration: Double
    public let isFinished: Bool

    public init(libraryItemId: String, currentTime: Double, duration: Double, isFinished: Bool) {
        self.libraryItemId = libraryItemId
        self.currentTime = currentTime
        self.duration = duration
        self.isFinished = isFinished
    }
}

struct MeResponse: Decodable {
    let mediaProgress: [MediaProgress]
}

/// One audio file of a book. `index` is the server's own track number (from 1).
public struct AudioTrack: Decodable, Sendable, Equatable {
    public let index: Int
    public let duration: Double
    public let mimeType: String?

    public init(index: Int, duration: Double, mimeType: String? = nil) {
        self.index = index
        self.duration = duration
        self.mimeType = mimeType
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
}

extension RawItem {
    var book: Book {
        Book(id: id, title: media.metadata.title ?? "Untitled", author: media.metadata.authorName ?? "",
             narrator: media.metadata.narratorName ?? "", summary: media.metadata.description ?? "",
             duration: media.duration ?? 0, progress: userMediaProgress)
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
        self.clientName = "Unfold"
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

/// An open listening session: the server's record of this play, and the tracks to stream.
public struct PlaybackSession: Decodable, Sendable, Equatable {
    public let id: String
    public let libraryItemId: String
    public let displayTitle: String?
    public let displayAuthor: String?
    public let currentTime: Double
    public let duration: Double
    public let audioTracks: [AudioTrack]

    public init(id: String, libraryItemId: String, displayTitle: String?, displayAuthor: String?,
                currentTime: Double, duration: Double, audioTracks: [AudioTrack]) {
        self.id = id
        self.libraryItemId = libraryItemId
        self.displayTitle = displayTitle
        self.displayAuthor = displayAuthor
        self.currentTime = currentTime
        self.duration = duration
        self.audioTracks = audioTracks
    }
}

struct SyncBody: Encodable {
    let currentTime: Double
    let timeListened: Double
    let duration: Double
}
