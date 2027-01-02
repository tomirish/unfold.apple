import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// A server with six accounts. Ada, an admin, has four books, Ben none, and what Carol has can't be told.
final class UsersServer: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var deleted: Set<String> = []
    private let isOld: Bool
    private let refusesDelete: Bool
    /// What was asked: "GET /api/users".
    var asked: [String] { lock.withLock { log } }

    init(isOld: Bool = false, refusesDelete: Bool = false) {
        self.isOld = isOld
        self.refusesDelete = refusesDelete
    }

    private static func progress(_ id: String, _ title: String?, _ author: String?, part: Double, daysAgo: Double, more: String = "") -> String {
        let at = (Date().timeIntervalSince1970 - daysAgo * 86400 - 60) * 1000
        func text(_ words: String?) -> String { words.map { "\"\($0)\"" } ?? "null" }
        return #"{"id":"p-\#(id)","libraryItemId":"\#(id)","episodeId":null,"displayTitle":\#(text(title)),"displayAuthor":\#(text(author)),"duration":36000,"currentTime":\#(36000 * part),"progress":\#(part),"isFinished":\#(part == 1),"finishedAt":\#(part == 1 ? "\(at)" : "null"),"lastUpdate":\#(at)\#(more)}"#
    }

    private func user(_ id: String, _ name: String, _ type: String, daysAgo: Double?, book: String? = nil, more: String = "") -> String {
        let at = daysAgo.map { "\((Date().timeIntervalSince1970 - $0 * 86400 - 60) * 1000)" } ?? "null"
        let session = isOld ? "" : #","latestSession":\#(book.map { #"{"displayTitle":"\#($0)","updatedAt":\#(at)}"# } ?? "null")"#
        return #"{"id":"\#(id)","username":"\#(name)","type":"\#(type)","lastSeen":\#(at),"permissions":{"download":true}\#(session)\#(more)}"#
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let path = request.url?.path() ?? "", method = request.httpMethod ?? "GET"
        func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
        let gone = lock.withLock { () -> Set<String> in
            log.append("\(method) \(path)")
            if method == "DELETE", !refusesDelete { deleted.insert(path.components(separatedBy: "/").last ?? "") }
            return deleted
        }
        if method == "DELETE" { return HTTPResponse(status: refusesDelete ? 500 : 200, body: Data("{}".utf8)) }
        switch path {
        case "/status": return ok(#"{"app":"audiobookshelf","serverVersion":"2.39.0","authMethods":["local"]}"#)
        case "/api/libraries": return ok(#"{"libraries":[{"id":"lib","name":"Audiobooks","mediaType":"book"}]}"#)
        case "/api/libraries/lib/items":
            return ok(#"{"results":[{"id":"b2","media":{"metadata":{"title":"Copper Sky","authorName":"Owen Tarr"},"duration":36000}}],"total":1}"#)
        case "/api/me/items-in-progress": return ok(#"{"libraryItems":[]}"#)
        case "/api/me": return ok(#"{"mediaProgress":[],"bookmarks":[]}"#)
        case "/api/users":
            let all = [("dora", user("dora", "dora", "user", daysAgo: nil)), ("carol", user("carol", "carol", "guest", daysAgo: 33)),
                       ("ben", user("ben", "ben", "user", daysAgo: 12, book: "The Long Road North")),
                       ("eli", user("eli", "eli", "user", daysAgo: 25, book: "Quiet Engines", more: #","isActive":false"#)),
                       ("ada", user("ada", "ada", "admin", daysAgo: 0.5, book: "Salt and Iron")), ("u1", user("u1", "demo", "root", daysAgo: 0, book: "Field Notes"))]
            return ok(#"{"users":[\#(all.filter { !gone.contains($0.0) }.map(\.1).joined(separator: ","))]}"#)
        case "/api/users/online": return ok(#"{"openSessions":[{"userId":"u1","updatedAt":\#(Date().timeIntervalSince1970 * 1000)}]}"#)
        case "/api/users/ada":
            let books = [Self.progress("b4", "Paper Winter", "Lena Sorensen", part: 1, daysAgo: 40), Self.progress("b2", "Copper Sky", nil, part: 1, daysAgo: 4),
                         Self.progress("b3", nil, nil, part: 1, daysAgo: 9), Self.progress("b1", "Salt and Iron", "Mara Quinn", part: 0.77, daysAgo: 0.5)]
            return ok(#"{"id":"ada","mediaProgress":[\#(books.joined(separator: ","))]}"#)
        case "/api/users/ada/listening-stats": return ok(#"{"totalTime":735000,"items":{}}"#)
        case "/api/users/ben", "/api/users/u1": return ok(#"{"id":"ben","mediaProgress":[]}"#)
        case "/api/users/ben/listening-stats": return ok(#"{"totalTime":0}"#)
        default: return HTTPResponse(status: path.hasPrefix("/api/users/carol") ? 500 : 404, body: Data())
        }
    }
}

/// The pages of other people, for admins.
@MainActor
@Suite(.serialized)
struct UsersPageTests {
    private func subviews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + subviews(type, in: $0) }
    }

    /// A row that opens a page.
    private func tap(_ row: Int, in window: UIWindow) throws {
        let list = try #require(subviews(UICollectionView.self, in: window).first), path = IndexPath(item: row, section: 0)
        list.selectItem(at: path, animated: false, scrollPosition: [])
        list.delegate?.collectionView?(list, didSelectItemAt: path)
    }

    private func bar(_ window: UIWindow) -> UINavigationBar? { subviews(UINavigationBar.self, in: window).first }

    private func controllers(_ controller: UIViewController?) -> [UIViewController] { controller.map { [$0] + $0.children.flatMap(controllers) } ?? [] }

    private func show(_ server: UsersServer, me: String = "u1", @ViewBuilder _ page: (UsersModel, ABSClient) -> some View) async throws -> UIWindow {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: store) { SilentEngine() }
        await app.start()
        await app.library?.load()
        let client = try #require(app.client), model = UsersModel(api: client, myID: me)
        await model.load()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 440, height: 1100)
        window.traitOverrides.horizontalSizeClass = .compact
        window.rootViewController = UIHostingController(rootView: NavigationStack { page(model, client) }.environment(app).environment(\.downloadStore, store))
        window.makeKeyAndVisible()
        return window
    }

    @Test func theListSaysWhoListensToWhat() async throws {
        let window = try await show(UsersServer()) { UsersView(model: $0, client: $1) }
        defer { window.isHidden = true }
        try await expect(window, says: ["Users", "demo", "Root", "Listening now · Field Notes", "ada", "Admin", "12 hours ago · Salt and Iron",
                                        "12 days ago · The Long Road North", "Off · 25 days ago · Quiet Engines", "carol", "Guest", "Last month", "dora", "Never signed in"])
        let lines = try Screen.lines(of: window).sorted { $0.place.minY > $1.place.minY }.map(\.text)
        let order = ["Listening now", "12 hours", "12 days", "25 days", "Last month", "Never"].map { words in lines.firstIndex { $0.contains(words) } ?? -1 }
        #expect(order == order.sorted() && !order.contains(-1), "\(lines)")
    }

    @Test func anOlderServerHasTheListWithoutBooks() async throws {
        let window = try await show(UsersServer(isOld: true)) { UsersView(model: $0, client: $1) }
        defer { window.isHidden = true }
        try await expect(window, says: ["Listening now", "12 hours ago", "12 days ago", "Never signed in"], not: ["Salt and Iron"])
    }

    @Test func aTapOpensThePageOfThatUser() async throws {
        let server = UsersServer(), window = try await show(server) { UsersView(model: $0, client: $1) }
        defer { window.isHidden = true }
        try await expect(window, says: ["12 hours ago · Salt and Iron"])
        try tap(1, in: window)
        // The author the server leaves out is the library's.
        try await expect(window, says: ["ada", "Admin · Listened 12 hours ago", "3", "Finished", "1", "In Progress", "204 h", "Listened", "Books", "Salt and Iron", "Mara Quinn",
                                        "77% · 12 hours ago", "Copper Sky", "Owen Tarr", "Finished · 4 days ago", "A book that is not in this library",
                                        "Finished · 9 days ago", "All 4 Books"], not: ["Paper Winter", "0%"])
        #expect(bar(window)?.buttonNames.contains("Edit User") == true)
        #expect(!server.asked.contains { $0.hasPrefix("GET /api/users/ben") })
    }

    @Test func allTheBooksAreOnAPageOfTheirOwn() async throws {
        let window = try await show(UsersServer()) { model, client in
            let listening = model.listening(of: "ada")
            AllUserBooks(listening: listening, client: client).task { await listening.load() }
        }
        defer { window.isHidden = true }
        try await expect(window, says: ["All Books", "Salt and Iron", "77% · 12 hours ago", "Copper Sky", "Finished · 9 days ago", "Paper Winter", "Lena Sorensen", "Finished · last month"])
    }

    @Test func whoNeverListenedHasAQuietPage() async throws {
        let window = try await show(UsersServer()) { UserPage(model: $0, userID: "ben", client: $1) }
        defer { window.isHidden = true }
        try await expect(window, says: ["ben", "User · Listened 12 days ago", "No Books Yet", "A book ben listens to shows up here"], not: ["In Progress", "All 0 Books", "Salt and Iron"])
    }

    @Test func theAccountCanBeChangedWhenTheBooksCantLoad() async throws {
        let window = try await show(UsersServer()) { UserPage(model: $0, userID: "carol", client: $1) }
        defer { window.isHidden = true }
        try await expect(window, says: ["carol", "Guest · Last seen last month", "Can't Load the Books", "Try Again"])
        #expect(bar(window)?.buttonNames.contains("Edit User") == true)
    }

    /// An admin may change nothing of root's account, and root may.
    @Test(arguments: [("ada", false), ("u1", true)]) func thereIsNoPencilWhereNothingCanBeChanged(me: String, hasPencil: Bool) async throws {
        let window = try await show(UsersServer(), me: me) { UserPage(model: $0, userID: "u1", client: $1) }
        defer { window.isHidden = true }
        try await expect(window, says: ["demo", "Root · Listening now", "No Books Yet"])
        #expect(bar(window)?.buttonNames.contains("Edit User") == hasPencil)
    }

    @Test(arguments: [("ben", ["Can Sign In", "Can Download", "Reset Password", "Set Password", "Delete ben"], []),
                      ("ada", ["Admin", "Can Download", "Reset Password"], ["Can Sign In", "Delete"])])
    func whatCanBeChangedOfSomebodyAndOfMyself(id: String, says: [String], not: [String]) async throws {
        let window = try await show(UsersServer(), me: "ada") { model, _ in EditUserView(model: model, userID: id) }
        defer { window.isHidden = true }
        try await expect(window, says: ["Edit User"] + says, not: not)
    }

    /// Deleted, both the sheet and the page go. Refused, the sheet stays and says so.
    @Test(arguments: [false, true]) func deletingClosesTheSheetAndThePage(isRefused: Bool) async throws {
        let server = UsersServer(refusesDelete: isRefused), window = try await show(server) { UsersView(model: $0, client: $1) }
        defer { window.isHidden = true }
        func stack() -> UINavigationController? { controllers(window.rootViewController).compactMap { $0 as? UINavigationController }.first }
        func top() -> UIViewController? {
            var top = window.rootViewController
            while let next = top?.presentedViewController { top = next }
            return top
        }
        try await expect(window, says: ["12 days ago · The Long Road North"])
        try tap(2, in: window)
        #expect(try await becomes { bar(window)?.buttonNames.contains("Edit User") == true })
        let item = try #require(bar(window)?.topItem), pencil = try #require((item.trailingItemGroups + [item.pinnedTrailingGroup].compactMap(\.self)).flatMap(\.barButtonItems).first)
        try #require(pencil.press())
        #expect(try await becomes { top() !== window.rootViewController && top()?.isBeingPresented == false })
        let sheet = try #require(top())
        func form() -> UICollectionView? { subviews(UICollectionView.self, in: sheet.view).first }
        #expect(try await becomes { form()?.numberOfSections == 3 })
        form()?.delegate?.collectionView?(try #require(form()), performPrimaryActionForItemAt: IndexPath(item: 0, section: 2))
        #expect(try await becomes { top() is UIAlertController })
        #expect(!server.asked.contains("DELETE /api/users/ben"))
        let question = try #require(top() as? UIAlertController)
        #expect(question.title == "Delete ben?")
        try #require(question.press("Delete"))
        #expect(try await becomes { server.asked.contains("DELETE /api/users/ben") })
        if isRefused {
            try await Task.sleep(for: .seconds(2))
            #expect(window.rootViewController?.presentedViewController != nil && stack()?.viewControllers.count == 2)
        } else {
            #expect(try await becomes { window.rootViewController?.presentedViewController == nil && stack()?.viewControllers.count == 1 })
            try await expect(window, says: ["Users", "12 hours ago"], not: ["12 days ago"])
        }
    }
}

private extension UIBarButtonItem {
    /// As a tap does. False when it does nothing.
    @MainActor func press() -> Bool {
        guard let action else { return false }
        return UIApplication.shared.sendAction(action, to: target, from: self, for: nil)
    }
}

private extension UIAlertController {
    /// Closes it as a tap on that button does. Only the button itself knows what it then does.
    @MainActor func press(_ title: String) -> Bool {
        guard let button = actions.first(where: { $0.title == title }), let handler = button.value(forKey: "handler") else { return false }
        dismiss(animated: false) { unsafeBitCast(handler as AnyObject, to: (@convention(block) (UIAlertAction) -> Void).self)(button) }
        return true
    }
}
