import SwiftUI
import Testing
import UIKit
@testable import Unfold

/// The lines of the small bar, which slide where they are too long for it.
@MainActor
@Suite(.serialized)
struct SlidingTextTests {
    private static let long = "A Very Long Name for Such a Small Bar, Volume Two"

    private func show(_ text: String, isStill: Bool) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: SlidingText(text: text, isStill: isStill).font(.title3).frame(width: 200))
        window.makeKeyAndVisible()
        return window
    }

    private func picture(_ window: UIWindow) -> Data {
        UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    }

    /// Whether anything moved in five seconds: longer than the wait before the first time.
    private func moves(_ window: UIWindow) async throws -> Bool {
        try await Task.sleep(for: .seconds(1))
        let first = picture(window)
        for _ in 0..<16 {
            try await Task.sleep(for: .milliseconds(250))
            if picture(window) != first { return true }
        }
        return false
    }

    @Test func whatIsTooLongSlides() async throws {
        let window = try show(Self.long, isStill: false)
        defer { window.isHidden = true }
        #expect(try await moves(window))
    }

    @Test func whatFitsNeverMoves() async throws {
        let window = try show("Three Parts", isStill: false)
        defer { window.isHidden = true }
        #expect(try await !moves(window))
        try await expect(window, says: ["Three Parts"])
    }

    /// With Reduce Motion or VoiceOver.
    @Test func whereNothingIsToMoveItIsCutOff() async throws {
        let window = try show(Self.long, isStill: true)
        defer { window.isHidden = true }
        #expect(try await !moves(window))
        try await expect(window, says: ["A Very Long"], not: ["Volume Two"])
    }

    /// It takes the room it is given and no more.
    @Test func itKeepsToItsRoom() {
        let size = UIHostingController(rootView: SlidingText(text: Self.long, isStill: false)).sizeThatFits(in: CGSize(width: 150, height: 100))
        #expect(size.width <= 150 && size.height < 30)
    }
}
