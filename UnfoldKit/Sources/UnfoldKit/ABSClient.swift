import Foundation

/// The Audiobookshelf API, as much of it as Unfold uses.
public struct ABSClient: Sendable {
    public let server: ServerAddress
    private let keeper: TokenKeeper
    private let transport: any HTTPTransport
    private let account: Account?

    /// With a `userID`, the client works for that person only: once someone else signs in, its
    /// calls fail as signed out rather than reach the other account.
    public init(server: ServerAddress, keeper: TokenKeeper, transport: any HTTPTransport, userID: String? = nil) {
        self.account = userID.map { Account(server: server, userID: $0) }
        self.server = server
        self.keeper = keeper
        self.transport = transport
    }

    // MARK: Before signing in

    /// GET /status, checked: it must be Audiobookshelf, new enough, with password sign-in.
    public static func status(of server: ServerAddress, transport: any HTTPTransport) async throws -> ServerStatus {
        let response = try await transport.exchange(URLRequest(url: server.endpoint("status")))
        guard response.status == 200,
              let status = try? JSONDecoder().decode(ServerStatus.self, from: response.body)
        else { throw ABSError.notAudiobookshelf }
        try status.check()
        return status
    }

    /// POST /login, asking for the refresh token back (`x-return-tokens`).
    public static func signIn(to server: ServerAddress, username: String, password: String,
                              transport: any HTTPTransport) async throws -> Credentials {
        var request = URLRequest(url: server.endpoint("login"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("true", forHTTPHeaderField: "x-return-tokens")
        request.httpBody = try JSONEncoder().encode(["username": username, "password": password])
        let response = try await transport.exchange(request)
        switch response.status {
        case 200..<300: break
        case 401: throw ABSError.wrongPassword
        case 429: throw ABSError.tooManyTries
        default: throw ABSError.server(response.status)
        }
        let user = try JSONDecoder().decode(LoginResponse.self, from: response.body).user
        guard let access = user.accessToken, let refresh = user.refreshToken else { throw ABSError.server(response.status) }
        return Credentials(server: server, userID: user.id, username: user.username,
                           isAdmin: user.type == "root" || user.type == "admin",
                           accessToken: access, refreshToken: refresh)
    }

    // MARK: The library

    /// Book libraries only: Unfold is for audiobooks.
    public func libraries() async throws -> [Library] {
        let data = try await get("api/libraries")
        return try decode(LibrariesResponse.self, data).libraries.filter { $0.mediaType == "book" }
    }

    public func items(in libraryID: String, page: Int, limit: Int) async throws -> ItemPage {
        let data = try await get("api/libraries/\(libraryID)/items", query: [
            URLQueryItem(name: "sort", value: "media.metadata.title"),
            URLQueryItem(name: "minified", value: "1"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "page", value: String(page)),
        ])
        let raw = try decode(RawItemPage.self, data)
        return ItemPage(books: raw.results.map(\.summary), total: raw.total)
    }

    /// Every book in a library, page by page until the server's total.
    public func allBooks(in libraryID: String, pageSize: Int = 200) async throws -> [BookSummary] {
        var books: [BookSummary] = []
        var page = 0
        while true {
            let next = try await items(in: libraryID, page: page, limit: pageSize)
            books += next.books
            if next.books.isEmpty || books.count >= next.total { return books }
            page += 1
        }
    }

    public func itemsInProgress() async throws -> [BookSummary] {
        try decode(InProgressResponse.self, try await get("api/me/items-in-progress")).libraryItems.map(\.summary)
    }

    /// Where the signed-in person is in each book, by library item id.
    public func progress() async throws -> [String: MediaProgress] {
        let list = try decode(MeResponse.self, try await get("api/me")).progressRows
        return Dictionary(list.compactMap { row in row.libraryItemId.map { ($0, row) } }, uniquingKeysWith: { a, _ in a })
    }

    public func book(_ id: String) async throws -> Book {
        let data = try await get("api/items/\(id)", query: [
            URLQueryItem(name: "expanded", value: "1"),
            URLQueryItem(name: "include", value: "progress"),
        ])
        return try decode(RawItem.self, data).book
    }

    /// The cover, fetched with the token rather than through a public URL.
    public func cover(of id: String, width: Int) async throws -> Data {
        try await get("api/items/\(id)/cover", query: [URLQueryItem(name: "width", value: String(width))])
    }

    // MARK: Sending

    func keeperToken() async throws -> String {
        try await keeper.accessToken(for: account)
    }

    func keeperRefresh(after rejected: String) async throws -> String {
        try await keeper.refresh(after: rejected, for: account)
    }

    func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        try await send("GET", path, query: query, body: nil)
    }

    func post(_ path: String, json: some Encodable) async throws -> Data {
        try await send("POST", path, query: [], body: try JSONEncoder().encode(json))
    }

    func send(_ method: String, _ path: String, body: some Encodable) async throws -> Data {
        try await send(method, path, query: [], body: try JSONEncoder().encode(body))
    }

    func send(_ method: String, _ path: String) async throws -> Data {
        try await send(method, path, query: [], body: nil)
    }

    /// One authorized call: on a 401 it refreshes once and tries again.
    func send(_ method: String, _ path: String, query: [URLQueryItem], body: Data?) async throws -> Data {
        let url = server.endpoint(path, query: query)
        func attempt(_ token: String) async throws -> HTTPResponse {
            var request = Self.request(url, token)
            request.httpMethod = method
            if let body {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = body
            }
            return try await transport.exchange(request)
        }
        let token = try await keeper.accessToken(for: account)
        var response = try await attempt(token)
        if response.status == 401 {
            response = try await attempt(try await keeper.refresh(after: token, for: account))
        }
        guard (200..<300).contains(response.status) else { throw ABSError.server(response.status) }
        return response.body
    }

    /// The same for an answer that goes into a file: the call is made here, and `call` says its status.
    func answer(to path: String, _ call: (any HTTPTransport, URLRequest) async throws -> Int) async throws -> Int {
        let url = server.endpoint(path)
        let token = try await keeper.accessToken(for: account)
        let status = try await transport.named { try await call($0, Self.request(url, token)) }
        guard status == 401 else { return status }
        let new = try await keeper.refresh(after: token, for: account)
        return try await transport.named { try await call($0, Self.request(url, new)) }
    }

    private static func request(_ url: URL, _ token: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw ABSError.server(200)
        }
    }
}

// MARK: Bookmarks

/// The bookmark calls, so tests can stand in for the server.
public protocol BookmarkAPI: Sendable {
    func bookmarks() async throws -> [Bookmark]
    func addBookmark(to bookID: String, at time: Double, title: String) async throws -> Bookmark
    func renameBookmark(_ bookmark: Bookmark, to title: String) async throws
    func deleteBookmark(_ bookmark: Bookmark) async throws
}

extension ABSClient: BookmarkAPI {
    /// Every bookmark the signed-in person has, from /api/me.
    public func bookmarks() async throws -> [Bookmark] {
        try decode(MeResponse.self, try await get("api/me")).bookmarkRows
    }

    public func addBookmark(to bookID: String, at time: Double, title: String) async throws -> Bookmark {
        let data = try await post("api/me/item/\(bookID)/bookmark", json: BookmarkBody(time: time, title: title))
        return try decode(Bookmark.self, data)
    }

    public func renameBookmark(_ bookmark: Bookmark, to title: String) async throws {
        _ = try await send("PATCH", "api/me/item/\(bookmark.libraryItemId)/bookmark",
                           body: BookmarkBody(time: bookmark.time, title: title))
    }

    public func deleteBookmark(_ bookmark: Bookmark) async throws {
        _ = try await send("DELETE", "api/me/item/\(bookmark.libraryItemId)/bookmark/\(Self.number(bookmark.time))")
    }

    /// A time as the server reads it back with Number(): "61.5", "60".
    static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }
}

struct BookmarkBody: Encodable {
    let time: Double
    let title: String
}
