import Foundation
@testable import UnfoldKit

enum Fixture {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    static func names() -> [String] {
        let urls = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Fixtures") ?? []
        return urls.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }
}

/// Settings of a test's own, gone with it. A suite of UserDefaults leaves a file in ~/Library/Preferences each
/// time, and tens of thousands of them made every setting on the Mac slow.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    init() { super.init(suiteName: nil)! }

    override func object(forKey name: String) -> Any? { lock.withLock { values[name] } }

    override func removeObject(forKey name: String) { lock.withLock { values[name] = nil } }

    /// There and back as a property list, as in a file: what can't be kept fails here too, and a number is any number.
    override func set(_ value: Any?, forKey name: String) {
        guard let value else { return removeObject(forKey: name) }
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: [name: value], format: .binary, options: 0)
            let kept = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            lock.withLock { values[name] = kept?[name] }
        } catch {
            fatalError("\(name) can't be kept in the settings: \(error)")
        }
    }

    override func set(_ value: Int, forKey name: String) { set(value as Any?, forKey: name) }
    override func set(_ value: Double, forKey name: String) { set(value as Any?, forKey: name) }
    override func set(_ value: Float, forKey name: String) { set(value as Any?, forKey: name) }
    override func set(_ value: Bool, forKey name: String) { set(value as Any?, forKey: name) }
}

/// A stand-in for the network: answers each request with `handler`, and keeps what it was sent.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: @Sendable (URLRequest) throws -> HTTPResponse
    private var log: [URLRequest] = []

    init(_ handler: @escaping @Sendable (URLRequest) throws -> HTTPResponse) {
        self.handler = handler
    }

    var requests: [URLRequest] { lock.withLock { log } }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let handle = lock.withLock { () -> @Sendable (URLRequest) throws -> HTTPResponse in
            log.append(request)
            return handler
        }
        return try handle(request)
    }

    /// Answers by path ("/status", "/api/libraries"), 404 for anything else.
    static func routes(_ table: [String: (Int, String)]) -> FakeTransport {
        FakeTransport { request in
            let path = request.url?.path() ?? ""
            guard let (status, fixture) = table[path] else { return HTTPResponse(status: 404, body: Data()) }
            return HTTPResponse(status: status, body: fixture.isEmpty ? Data() : try Fixture.data(fixture))
        }
    }
}

extension URLRequest {
    var path: String { url?.path() ?? "" }
    var bodyJSON: [String: Any] {
        guard let httpBody, let object = try? JSONSerialization.jsonObject(with: httpBody) as? [String: Any] else { return [:] }
        return object
    }
}

enum Sample {
    static let server = try! ServerAddress(parsing: "books.example.com")

    static func credentials(access: String = "access-1", refresh: String = "refresh-1") -> Credentials {
        Credentials(server: server, userID: "u1", username: "demo", isAdmin: false,
                    accessToken: access, refreshToken: refresh)
    }

    static let refreshBody = Data(#"{"user":{"id":"u1","username":"demo","type":"user","accessToken":"access-2","refreshToken":"refresh-2"}}"#.utf8)
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}

/// Holds every token refresh until `open()`, so a test can act while one is on its way.
final class GatedTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var log: [URLRequest] = []

    var requests: [URLRequest] { lock.withLock { log } }

    func open() { lock.withLock { isOpen = true } }

    func arrived(_ path: String) async {
        while !requests.contains(where: { $0.path == path }) { try? await Task.sleep(for: .milliseconds(1)) }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        lock.withLock { log.append(request) }
        guard request.path == "/auth/refresh" else { return HTTPResponse(status: 200, body: Data()) }
        while !lock.withLock({ isOpen }) { try await Task.sleep(for: .milliseconds(1)) }
        return HTTPResponse(status: 200, body: Sample.refreshBody)
    }
}

/// A store that refuses to save while told to, like a Keychain that says no.
final class StubbornStore: SecretStore, @unchecked Sendable {
    struct Refused: Error {}
    private let lock = NSLock()
    private var stored: Credentials?
    private var refusing = false
    private var locked = false

    init(_ credentials: Credentials? = nil) { stored = credentials }

    var refuses: Bool {
        get { lock.withLock { refusing } }
        set { lock.withLock { refusing = newValue } }
    }

    /// Not readable, like the Keychain before the first unlock.
    var isLocked: Bool {
        get { lock.withLock { locked } }
        set { lock.withLock { locked = newValue } }
    }

    func load() throws -> Credentials? {
        try lock.withLock {
            if locked { throw SecretsLocked() }
            return stored
        }
    }
    func save(_ credentials: Credentials) throws {
        try lock.withLock {
            if refusing { throw Refused() }
            stored = credentials
        }
    }
    func delete() throws { lock.withLock { stored = nil } }
}

/// Settings of a test's own. Rewinding is off: most tests are about places that must not move by
/// themselves, and `RewindTests` turns it on.
@MainActor
func noRewind() -> PlaybackSettings {
    let settings = PlaybackSettings(defaults: MemoryDefaults())
    settings.rewinds = false
    return settings
}

/// The same numbers every time for the same seed.
struct Dice {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1 }

    mutating func roll(_ sides: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % UInt64(sides))
    }
    mutating func chance(_ percent: Int) -> Bool { roll(100) < percent }
}

/// "16 h 10 min left" with the spaces that don't break in its time, as `DurationText` writes it.
func hard(_ words: String) -> String {
    words.replacing(/(\d) (h|min|m)\b/) { "\($0.1)\u{a0}\($0.2)" }.replacing(/h (\d)/) { "h\u{a0}\($0.1)" }
}
