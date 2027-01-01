import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

private struct NoServer: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResponse { throw URLError(.notConnectedToInternet) }
}

/// The sign-in page above the keyboard. It moved further than it had to, and left the logo cut in two
/// by the top of the screen.
@MainActor
@Suite(.serialized)
struct SignInScrollTests {
    private func subviews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { ($0 as? T).map { [$0] } ?? subviews(type, in: $0) }
    }

    private func show(_ size: UIContentSizeCategory, address: String = "books.example.com", frame: CGRect? = nil) async throws -> (UIWindow, UICollectionView) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let model = SignInModel(transport: NoServer())
        model.address = address
        let page = UIHostingController(rootView: SignInView(model: model)
            .environment(AppModel(store: InMemorySecretStore(), transport: NoServer())))
        page.traitOverrides.preferredContentSizeCategory = size
        let window = UIWindow(windowScene: scene)
        if let frame { window.frame = frame }
        window.rootViewController = page
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1))
        return (window, try #require(subviews(UICollectionView.self, in: page.view).first))
    }

    @Test func thePageMovesNoFurtherThanTheButtonNeeds() async throws {
        let (window, list) = try await show(.large)
        defer { window.isHidden = true }
        let password = try #require(subviews(UITextField.self, in: list).first { $0.isSecureTextEntry })
        password.becomeFirstResponder()
        try await Task.sleep(for: .seconds(2))
        let button = try #require(list.layoutAttributesForItem(at: IndexPath(item: 0, section: list.numberOfSections - 1)))
        let bottom = list.contentOffset.y + list.bounds.height - list.adjustedContentInset.bottom
        let isAtTop = list.contentOffset.y <= 1 - list.adjustedContentInset.top
        #expect(button.frame.maxY <= bottom + 1, "the button is under the keyboard")
        #expect(isAtTop || bottom - button.frame.maxY < 60, "\(bottom - button.frame.maxY) points of room under the button")
    }

    /// Goes through the fields as a password manager does, then puts the keyboard away.
    @Test(arguments: [0, 400], [UIContentSizeCategory.large, .accessibilityExtraLarge])
    func thePageIsNotLeftScrolled(pause: Int, size: UIContentSizeCategory) async throws {
        let (window, list) = try await show(size)
        defer { window.isHidden = true }
        for order in [[2], [1, 2]] {
            for index in order {
                // Looked up each time: a row that scrolled away has no field.
                let fields = subviews(UITextField.self, in: list)
                guard index < fields.count else { continue }
                fields[index].becomeFirstResponder()
                try await Task.sleep(for: .milliseconds(pause))
            }
            window.endEditing(true)
            try await Task.sleep(for: .seconds(1.5))
            let top = -list.adjustedContentInset.top
            let last = max(top, list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height)
            #expect(list.contentOffset.y >= top - 1 && list.contentOffset.y <= last + 1,
                    "fields \(order): at \(list.contentOffset.y), may be \(top) to \(last)")
        }
    }

    /// The name was broken in two, and the example of an address was a third of the size of the text beside it.
    @Test func theLargestTextIsWholeAndLarge() async throws {
        let (window, _) = try await show(.accessibilityExtraExtraExtraLarge, address: "", frame: CGRect(x: 0, y: 0, width: 382, height: 1800))
        defer { window.isHidden = true }
        try await expect(window, says: ["AudioLibrary", "https://", "books.example.com"])
        let lines = try Screen.lines(of: window)
        let scheme = try #require(lines.first { $0.text.hasPrefix("https") }?.place), example = try #require(lines.first { $0.text.hasPrefix("books.example.com") }?.place)
        #expect(lines.contains { $0.text == "AudioLibrary" } && example.width > scheme.width, "\(scheme) \(example)")
    }

    /// On the whole app's page, signed out: the address is there to read, and the server has heard nothing.
    @Test func aLinkFillsInTheAddressAndNothingElse() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let server = SmallServer(), app = AppModel(store: InMemorySecretStore(), transport: server)
        await app.start()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: RootView().environment(app))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await expect(window, says: ["AudioLibrary", "Sign In"], not: ["linked.example.com"])
        app.prefillSignIn("linked.example.com")
        try await expect(window, says: ["linked.example.com", "Username"])
        // Longer than the page waits before it checks an address someone types.
        try await Task.sleep(for: .seconds(1.5))
        #expect(app.signIn.username.isEmpty && app.signIn.password.isEmpty && server.requests.isEmpty)
    }

    @Test func aLinkChangesNothingForSomeoneSignedIn() async throws {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: SmallServer(), downloadStore: store) { SilentEngine() }
        await app.start()
        let player = try #require(app.player)
        app.prefillSignIn("linked.example.com")
        #expect(app.player === player && app.credentials == person() && app.signIn.address.isEmpty && !app.isAskingToSignIn)
    }
}
