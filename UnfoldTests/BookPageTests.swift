import Foundation
import SwiftUI
import Testing
@testable import Unfold
@testable import UnfoldKit

/// Answers a book's page as told: with the book, with a cancelled call, or not at all.
private final class PageServer: HTTPTransport, @unchecked Sendable {
    enum Answer { case book, cancelled, offline, never }
    private let lock = NSLock()
    private var answers: [Answer]
    private var count = 0
    init(_ answers: Answer...) { self.answers = answers }
    var asked: Int { lock.withLock { count } }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let answer = lock.withLock {
            count += 1
            return answers.count > 1 ? answers.removeFirst() : answers[0]
        }
        switch answer {
        case .book:
            let item = #"{"id":"b1","media":{"metadata":{"title":"Three Parts","authorName":"Ben Example"},"duration":36000}}"#
            return HTTPResponse(status: 200, body: Data(item.utf8))
        case .cancelled: throw URLError(.cancelled)
        case .offline: throw URLError(.notConnectedToInternet)
        case .never:
            // As URLSession does it when the task waiting for it is cancelled.
            do { try await Task.sleep(for: .seconds(60)) } catch { throw URLError(.cancelled) }
            throw URLError(.timedOut)
        }
    }
}

/// A book's page always ends with the book or with a reason and Try Again, never with a spinner for good.
@MainActor
struct BookPageTests {
    private func client(_ server: PageServer) -> ABSClient {
        ABSClient(server: person().server, keeper: TokenKeeper(store: InMemorySecretStore(person()), transport: server), transport: server)
    }

    /// The call was cancelled and the page is still there.
    @Test func aCancelledCallSaysSoAndCanBeTriedAgain() async {
        let page = BookPage(), server = PageServer(.cancelled, .book)
        await page.load("b1", from: client(server), library: nil)
        #expect(page.book == nil && page.failure == .offline)
        await page.load("b1", from: client(server), library: nil)
        #expect(page.book?.title == "Three Parts" && page.failure == nil)
    }

    /// SwiftUI cancelled the task the page loads in.
    @Test func aCancelledTaskDoesNotLeaveThePageSpinning() async {
        let page = BookPage(), server = PageServer(.never, .book)
        let task = Task { await page.load("b1", from: client(server), library: nil) }
        while server.asked == 0 { await Task.yield() }
        task.cancel()
        await task.value
        #expect(page.book == nil && page.failure == .offline)
        await page.load("b1", from: client(server), library: nil)
        #expect(page.book != nil && page.failure == nil)
    }

    /// Going away while a page that is there loads again takes nothing from it.
    @Test func aBookThatIsThereStays() async {
        let page = BookPage(), server = PageServer(.book, .cancelled)
        await page.load("b1", from: client(server), library: nil)
        await page.load("b1", from: client(server), library: nil)
        #expect(page.book != nil && page.failure == nil)
    }

    @Test func noConnectionStillSaysSo() async {
        let page = BookPage()
        await page.load("b1", from: client(PageServer(.offline)), library: nil)
        #expect(page.book == nil && page.failure == .offline)
    }
    /// On a closed Duo "Remove Download" had two lines in its half. The buttons are as high as with the shortest word.
    @Test func theWordsOfAButtonKeepToOneLine() {
        func height(_ title: String, width: CGFloat) -> CGFloat {
            let buttons = BookButtons {
                Button {} label: { HalfLabel(title: title, symbol: "trash") }.buttonStyle(.bordered)
                Button {} label: { HalfLabel(title: "Add to Up Next", symbol: "text.badge.plus") }.buttonStyle(.bordered)
            }.dynamicTypeSize(.large)
            return UIHostingController(rootView: buttons).sizeThatFits(in: CGSize(width: width, height: 1000)).height
        }
        for width in [350.0, 370, 402] { #expect(height("Remove Download", width: width) == height("Trash", width: width), "\(width)") }
    }
}
