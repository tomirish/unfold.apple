import Foundation

/// The same numbers every time for the same seed.
struct Dice {
    private var state: UInt64
    init(_ seed: Int) {
        state = UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15 | 1
        for _ in 0..<8 { _ = roll(2) }
    }

    mutating func roll(_ sides: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state >> 1) % sides
    }
    mutating func chance(_ percent: Int) -> Bool { roll(100) < percent }
    mutating func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * Double(roll(1_000_000)) / 1e6 }
    mutating func pick<T>(_ all: [T]) -> T { all[roll(all.count)] }
}

/// A made-up library of 600 books, shaped like a real one: most are one long file with chapters,
/// some have 100 chapters, some come as many files, up to 300 of them, and a few are odd.
struct MadeUpBook: Sendable {
    let id: String, title: String, author: String
    let tracks: [Double]
    let chapters: [Chapter]
    let addedAt: Double
    var duration: Double { tracks.reduce(0, +) }
    /// Series of eight, one after the other; every tenth book stands alone.
    let series: (id: String, number: Int)?

    static func library(_ count: Int = 600) -> [MadeUpBook] {
        var dice = Dice(600)
        return (0..<count).map { n in
            let hours = dice.between(3, 30)
            let (files, marks): (Int, Int)
            switch n % 20 {
            case 0, 1: (files, marks) = (1, 100 + dice.roll(40))
            case 2, 3, 4: (files, marks) = (20 + dice.roll(60), 0)
            case 5 where n % 40 == 5: (files, marks) = (300, 0)
            case 6: (files, marks) = (1, 0)
            default: (files, marks) = (1, 5 + dice.roll(40))
            }
            let tracks = (0..<files).map { _ in hours * 3600 / Double(files) * dice.between(0.6, 1.4) }
            let total = tracks.reduce(0, +)
            var chapters: [Chapter] = [], at = 0.0
            if files > 1 {
                for (i, length) in tracks.enumerated() {
                    chapters.append(Chapter(id: i, start: at, end: at + length, title: "Part \(i + 1)"))
                    at += length
                }
            } else {
                for i in 0..<marks {
                    let end = total * Double(i + 1) / Double(marks)
                    chapters.append(Chapter(id: i, start: at, end: end, title: "Chapter \(i + 1)"))
                    at = end
                }
            }
            return MadeUpBook(id: "book-\(n)", title: "Made-up Book \(n)", author: "Author \(n % 87)", tracks: tracks,
                              chapters: chapters, addedAt: 1_790_000_000_000 + Double(n) * 1000,
                              series: n % 10 == 9 ? nil : ("series-\(n / 8)", n % 8 + 1))
        }
    }
}

/// How the connection is. It changes under the app's feet.
enum Weather: CaseIterable {
    /// Answers in a moment.
    case good
    /// Answers after 1 to 20 seconds; Unfold gives up after 15.
    case slow
    /// Three calls in ten are lost: on the way there, or on the way back with the work done.
    case lossy
    /// A tunnel: nothing gets out. Some calls fail at once, some only after 15 seconds.
    case gone
    /// The connection is fine and the server is not: 502, a proxy's page, half an answer.
    case broken
}

/// Audiobookshelf as Unfold sees it over HTTP, with its listening rules (read in its source for
/// 2.39.0 and 3.0.0) and the weather in between.
final class MadeUpServer: @unchecked Sendable {
    struct Row { var time: Double, updatedAt: Double, isFinished = false }
    private struct Open { let device: String, book: String }

    let books: [MadeUpBook]
    private let byID: [String: MadeUpBook]
    private let time = VirtualTime.shared
    private var dice: Dice

    var weather = Weather.good { didSet { if weather != oldValue { weatherSince = time.seconds } } }
    private(set) var weatherSince = 0.0
    private(set) var rows: [String: Row] = [:]
    private var open: [String: Open] = [:]
    private var opened = 0
    private(set) var bookOfSession: [String: String] = [:]
    private var marks: [[String: Any]] = []
    /// The person's one playlist, Up Next; gone when it is empty.
    private var playlist: (id: String, about: [String: Any], books: [String])?
    private var playlists = 0
    private(set) var heard = 0.0
    private var heardLocally: [String: Double] = [:]
    /// Every call that left the app, and how many got an answer.
    private(set) var asked = 0
    private(set) var askedByPath: [String: Int] = [:]
    /// When each session was last written to.
    private(set) var synced: [String: Double] = [:]

    private var access = "a-0", refresh = "r-0", formerRefresh = ("", 0.0), tokens = 0, accessUntil = 3600.0

    init(seed: Int) {
        dice = Dice(seed &+ 7_000_003)
        books = MadeUpBook.library()
        byID = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
    }

    func book(_ id: String) -> MadeUpBook { byID[id]! }
    var heardInAll: Double { heard + heardLocally.values.reduce(0, +) }
    private var stamp: Double { time.date.timeIntervalSince1970 * 1000 }

    /// A sign-in by password.
    func signIn() -> Credentials {
        renew()
        return Credentials(server: try! ServerAddress(parsing: "books.example.com"), userID: "u1", username: "reader",
                           isAdmin: false, accessToken: access, refreshToken: refresh)
    }

    func takes(_ token: String) -> Bool { token == access && time.seconds < accessUntil }

    /// Books taken off Continue Listening, until their place changes.
    private var hidden: Set<String> = []

    /// Open sessions live in memory only.
    func restart() { open = [:] }

    /// Another device puts the book somewhere.
    func moveElsewhere(_ book: String, to place: Double) { rows[book] = Row(time: place, updatedAt: stamp) }

    private func renew() {
        tokens += 1
        formerRefresh = (refresh, time.seconds + 60)
        (access, refresh, accessUntil) = ("a-\(tokens)", "r-\(tokens)", time.seconds + 3600)
    }

    // MARK: The way there and back

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        asked += 1
        let path = request.url?.path() ?? ""
        askedByPath[path.split(separator: "/").filter { !$0.contains("-") }.joined(separator: "/"), default: 0] += 1
        do {
            switch weather {
            case .good:
                try await time.sleep(dice.between(0.01, 0.15))
                let answer = handle(request)
                try await time.sleep(dice.between(0.01, 0.15))
                return answer
            case .slow:
                let there = dice.between(0.5, 10), back = dice.between(0.5, 10)
                try await time.sleep(there)
                let answer = handle(request)
                if there + back > 15 {
                    try await time.sleep(15 - there)
                    throw URLError(.timedOut)
                }
                try await time.sleep(back)
                return answer
            case .lossy:
                try await time.sleep(dice.between(0.05, 2))
                if dice.chance(15) {
                    if dice.chance(50) { try await time.sleep(13) }
                    throw URLError(.networkConnectionLost)
                }
                let answer = handle(request)
                if dice.chance(18) {
                    if dice.chance(50) { try await time.sleep(13) }
                    throw URLError(.timedOut)
                }
                try await time.sleep(dice.between(0.05, 2))
                return answer
            case .gone:
                if dice.chance(30) {
                    try await time.sleep(15)
                    throw URLError(.timedOut)
                }
                try await time.sleep(0.01)
                throw URLError(.notConnectedToInternet)
            case .broken:
                try await time.sleep(dice.between(0.02, 0.5))
                switch dice.roll(4) {
                case 0: return HTTPResponse(status: 502, body: Data("Bad Gateway".utf8))
                case 1 where request.httpMethod == "GET": return HTTPResponse(status: 200, body: Data("<html>One moment</html>".utf8))
                case 2:
                    let answer = handle(request)
                    return HTTPResponse(status: answer.status, body: answer.body.prefix(answer.body.count / 2))
                default: return HTTPResponse(status: 500, body: Data())
                }
            }
        } catch is CancellationError {
            throw URLError(.cancelled)
        }
    }

    /// Seconds of audio that arrive in one second of streaming.
    var streamSpeed: Double {
        switch weather {
        case .good: 40
        case .slow: 1.5
        case .lossy: 3
        case .gone, .broken: 0
        }
    }
    func isOpen(_ session: String) -> Bool { open[session] != nil }

    // MARK: The routes

    private func json(_ object: Any) -> HTTPResponse {
        HTTPResponse(status: 200, body: try! JSONSerialization.data(withJSONObject: object))
    }
    private func status(_ code: Int) -> HTTPResponse { HTTPResponse(status: code, body: Data("Error".utf8)) }
    private var ok: HTTPResponse { HTTPResponse(status: 200, body: Data("OK".utf8)) }

    /// Prints the calls that say or ask where a book is.
    var isTalkative = false

    private func handle(_ request: URLRequest) -> HTTPResponse {
        let answer = answer(request)
        let path = request.url?.path() ?? ""
        if isTalkative, request.httpMethod == "POST" || (path.contains("/items/") && !path.hasSuffix("cover")) {
            print("        server: \(request.httpMethod ?? "") \(path) \(answer.status) \(request.httpBody.map { String(decoding: $0.prefix(420), as: UTF8.self) } ?? "")")
        }
        return answer
    }

    private func answer(_ request: URLRequest) -> HTTPResponse {
        let parts = (request.url?.path() ?? "").split(separator: "/").map(String.init)
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        if parts == ["auth", "refresh"] {
            let given = request.value(forHTTPHeaderField: "x-refresh-token")
            guard given == refresh || (given == formerRefresh.0 && time.seconds < formerRefresh.1) else { return status(401) }
            if given == refresh { renew() }
            return json(["user": ["id": "u1", "username": "reader", "type": "user", "accessToken": access, "refreshToken": refresh]])
        }
        if parts.first == "logout" { return ok }
        guard takes(String((request.value(forHTTPHeaderField: "Authorization") ?? "").dropFirst("Bearer ".count))) else { return status(401) }
        switch (request.httpMethod ?? "GET", parts.count, parts.dropFirst().first ?? "") {
        case ("GET", 2, "libraries"):
            return json(["libraries": [["id": "all", "name": "Audiobooks", "mediaType": "book"],
                                       ["id": "few", "name": "Short Shelf", "mediaType": "book"]]])
        case ("GET", 4, "libraries"):
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func number(_ name: String) -> Int { query.first { $0.name == name }?.value.flatMap(Int.init) ?? 0 }
            if parts[3] == "playlists" { return json(["results": playlist.map { [whole($0)] } ?? []]) }
            if let filter = query.first(where: { $0.name == "filter" })?.value {
                let id = String(decoding: Data(base64Encoded: String(filter.dropFirst("series.".count)))!, as: UTF8.self)
                return json(["results": books.filter { $0.series?.id == id }.map { item($0, in: id) }])
            }
            let shelf = parts[2] == "all" ? books : Array(books.prefix(12))
            let from = min(shelf.count, number("page") * number("limit"))
            return json(["results": shelf[from..<min(shelf.count, from + number("limit"))].map { item($0) }, "total": shelf.count])
        case ("GET", 3, "me") where parts[2] == "items-in-progress":
            let begun = rows.filter { !$0.value.isFinished && $0.value.time > 0 }.sorted { $0.value.updatedAt > $1.value.updatedAt }
            return json(["libraryItems": begun.prefix(25).map { item(book($0.key)) }])
        case ("GET", 2, "me"):
            return json(["id": "u1", "permissions": ["download": true], "mediaProgress": rows.keys.sorted().map { progress($0)! }, "bookmarks": marks])
        case ("PATCH", 4, "me") where parts[2] == "progress":
            guard let isFinished = body["isFinished"] as? Bool else {
                // Hidden from Continue Listening: the place stays, the row is stamped, and the list of the
                // books in progress still has the book.
                hidden.insert(parts[3])
                rows[parts[3]]?.updatedAt = stamp
                return ok
            }
            // As in Audiobookshelf: no longer finished means back at the beginning.
            if !isFinished, rows[parts[3]]?.isFinished == true { rows[parts[3]]?.time = 0 }
            rows[parts[3], default: Row(time: 0, updatedAt: stamp)].isFinished = isFinished
            rows[parts[3]]?.updatedAt = stamp
            return ok
        case (let method, 5..., "me") where parts[4] == "bookmark":
            return bookmark(method, parts[3], parts.last ?? "", body)
        case ("GET", 3, "items"):
            guard let book = byID[parts[2]] else { return status(404) }
            return json(item(book, whole: true))
        case ("GET", 4, "items") where parts[3] == "cover":
            return HTTPResponse(status: 200, body: Data(repeating: 7, count: 20_000))
        case ("POST", 4, "items") where parts[3] == "play":
            guard let book = byID[parts[2]] else { return status(404) }
            let device = (body["deviceInfo"] as? [String: Any])?["deviceId"] as? String ?? ""
            for (id, session) in open where session.device == device { open[id] = nil }
            opened += 1
            let id = "session-\(opened)"
            open[id] = Open(device: device, book: book.id)
            bookOfSession[id] = book.id
            let row = rows[book.id]
            return json(["id": id, "libraryItemId": book.id, "displayTitle": book.title, "displayAuthor": book.author,
                         "currentTime": row?.isFinished == true ? 0 : row?.time ?? 0, "duration": book.duration,
                         "audioTracks": tracks(book), "chapters": chapters(book)])
        case (let method, 2..., "playlists"):
            return listed(method, parts, body)
        case ("POST", 3, "session") where parts[2] == "local":
            return local(body)
        case ("POST", 4, "session"):
            guard let session = open[parts[2]] else { return status(404) }
            if let place = body["currentTime"] as? Double {
                heard += body["timeListened"] as? Double ?? 0
                put(place, session.book, stamp: stamp)
                synced[parts[2]] = time.seconds
            }
            if parts[3] == "close" { open[parts[2]] = nil }
            return ok
        default:
            return status(404)
        }
    }

    /// The server refuses an order that isn't exactly the books it has, and drops an empty playlist.
    private func listed(_ method: String, _ parts: [String], _ body: [String: Any]) -> HTTPResponse {
        let given = (body["items"] as? [[String: Any]] ?? []).compactMap { $0["libraryItemId"] as? String }
        if parts.count == 2 {
            playlists += 1
            playlist = ("playlist-\(playlists)", body, given)
            return json(whole(playlist!))
        }
        guard var held = playlist, held.id == parts[2] else { return status(404) }
        switch (method, parts.last) {
        case ("POST", "add"): held.books += given.filter { !held.books.contains($0) }
        case ("POST", "remove"): held.books.removeAll(where: given.contains)
        case ("PATCH", _):
            guard given.sorted() == held.books.sorted() else { return status(400) }
            held.books = given
        case ("DELETE", _): held.books = []
        default: break
        }
        playlist = held.books.isEmpty ? nil : held
        return json(whole(held))
    }

    private func whole(_ playlist: (id: String, about: [String: Any], books: [String])) -> [String: Any] {
        ["id": playlist.id, "name": playlist.about["name"] ?? "", "description": playlist.about["description"] ?? "", "createdAt": 1,
         "items": playlist.books.map { ["libraryItemId": $0, "libraryItem": item(book($0))] }]
    }

    private func local(_ body: [String: Any]) -> HTTPResponse {
        guard let id = body["id"] as? String, let book = body["libraryItemId"] as? String, byID[book] != nil,
              let place = body["currentTime"] as? Double, let at = body["updatedAt"] as? Double else { return status(500) }
        heardLocally[id] = body["timeListening"] as? Double ?? 0
        if let row = rows[book], row.updatedAt > at { return ok }
        put(place, book, stamp: at)
        return ok
    }

    /// A first row is stamped now and never finished, whatever was sent.
    private func put(_ place: Double, _ id: String, stamp: Double) {
        guard var row = rows[id] else {
            rows[id] = Row(time: place, updatedAt: self.stamp)
            return
        }
        if book(id).duration - place <= 10 { row.isFinished = true } else if place != row.time { row.isFinished = false }
        if place != row.time { hidden.remove(id) }
        row.time = place
        row.updatedAt = stamp
        rows[id] = row
    }

    private func bookmark(_ method: String, _ book: String, _ last: String, _ body: [String: Any]) -> HTTPResponse {
        let at = body["time"] as? Double ?? Double(last)
        func isIt(_ mark: [String: Any]) -> Bool { mark["libraryItemId"] as? String == book && mark["time"] as? Double == at }
        switch method {
        case "POST":
            let mark: [String: Any] = ["libraryItemId": book, "time": at ?? 0, "title": body["title"] ?? "", "createdAt": stamp]
            marks.append(mark)
            return json(mark)
        case "DELETE":
            marks.removeAll(where: isIt)
            return ok
        default:
            guard let i = marks.firstIndex(where: isIt) else { return status(404) }
            marks[i]["title"] = body["title"] ?? ""
            return json(marks[i])
        }
    }

    private func progress(_ id: String) -> [String: Any]? {
        rows[id].map { ["id": "p-\(id)", "libraryItemId": id, "currentTime": $0.time, "duration": book(id).duration,
                        "isFinished": $0.isFinished, "lastUpdate": $0.updatedAt, "hideFromContinueListening": hidden.contains(id)] }
    }

    private func tracks(_ book: MadeUpBook) -> [[String: Any]] {
        book.tracks.enumerated().map {
            ["index": $0 + 1, "duration": $1, "mimeType": "audio/mpeg", "contentUrl": "/api/items/\(book.id)/file/\($0 + 1)"]
        }
    }

    private func chapters(_ book: MadeUpBook) -> [[String: Any]] {
        book.chapters.map { ["id": $0.id, "start": $0.start, "end": $0.end, "title": $0.title] }
    }

    private func item(_ book: MadeUpBook, whole: Bool = false, in series: String? = nil) -> [String: Any] {
        var about: [String: Any] = [
            "title": book.title, "authorName": book.author, "narratorName": "A Reader", "description": "<p>Made up.</p>",
            "seriesName": book.series.map { "\($0.id) #\($0.number)" } ?? ""]
        if let own = book.series, whole || series != nil {
            let one: [String: Any] = ["id": own.id, "name": own.id, "sequence": "\(own.number)"]
            about["series"] = whole ? [one] : one
        }
        var media: [String: Any] = ["duration": book.duration, "metadata": about]
        if whole {
            media["tracks"] = tracks(book)
            media["chapters"] = chapters(book)
        }
        var item: [String: Any] = ["id": book.id, "libraryId": "all", "media": media, "addedAt": book.addedAt]
        if whole, let progress = progress(book.id) { item["userMediaProgress"] = progress }
        return item
    }
}
