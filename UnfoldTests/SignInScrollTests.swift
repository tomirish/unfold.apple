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

    private func show(_ size: UIContentSizeCategory) async throws -> (UIWindow, UICollectionView) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let model = SignInModel(transport: NoServer())
        model.address = "books.example.com"
        let page = UIHostingController(rootView: SignInView(model: model)
            .environment(AppModel(store: InMemorySecretStore(), transport: NoServer())))
        page.traitOverrides.preferredContentSizeCategory = size
        let window = UIWindow(windowScene: scene)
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
}
